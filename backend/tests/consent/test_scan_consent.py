"""The face-scan agreement (screen 42), recorded on the server: who, when, which text version.
Withdrawing stops NEW scans; scans already taken stay until the user deletes them (choice B)."""

import pytest
from sqlalchemy import select, text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.models import ScanConsent, User
from app.routes import scan_routes
from app.services import scan_consent_service
from tests.scans.conftest import analysis, spot


def consents(db: Session, user: User) -> list[ScanConsent]:
    db.expire_all()
    return list(
        db.scalars(select(ScanConsent).where(ScanConsent.user_id == user.id).order_by("id"))
    )


@pytest.fixture
def agree(client, user_headers):
    def send(version: int = scan_consent_service.VERSION, headers=None):
        return client.post(
            "/me/scan-consent", json={"version": version}, headers=headers or user_headers
        )

    return send


@pytest.fixture
def scan(client, user_headers, ai, storage):
    ai.result = analysis([spot(x=700 + 10 * i) for i in range(4)])

    def send(data: bytes = b"photo", headers=None):
        return client.post("/me/scans", content=data, headers=headers or user_headers)

    return send


def other_user_headers(db: Session) -> dict[str, str]:
    from app.core.security import create_access_token

    user = User(full_name="Other", email="other@example.com", password_hash="x",
                email_verified=True)  # fmt: skip
    db.add(user)
    db.flush()
    return {"Authorization": f"Bearer {create_access_token(user.id, 'user')}"}


# ---------- reading the agreement ----------


def test_a_new_user_sees_the_text_and_has_not_agreed(client, user_headers):
    response = client.get("/me/scan-consent", headers=user_headers)
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    body = response.json()
    assert body["version"] == scan_consent_service.VERSION
    assert body["agreed"] is False and body["agreed_at"] is None
    assert body["title"] and body["agreement"] and body["agree_label"]
    assert len(body["points"]) >= 5


def test_the_text_says_what_withdrawing_does():
    """Choice B: the promise in the text must match the behaviour tested below."""
    said = " ".join(scan_consent_service.TEXT.points) + scan_consent_service.TEXT.withdraw_note
    assert "stay" in said and "delete" in said


def test_the_text_never_promises_a_diagnosis():
    words = " ".join(
        [scan_consent_service.TEXT.intro, *scan_consent_service.TEXT.points]
    ).lower()
    for banned in ("diagnos", "cure", "healthy skin", "disease"):
        assert banned not in words


@pytest.mark.parametrize("method", ["get", "post", "delete"])
def test_a_token_is_needed(client, method):
    assert getattr(client, method)("/me/scan-consent").status_code == 401


# ---------- no scan without it ----------


def test_a_scan_without_the_agreement_is_refused(scan, ai, db, app_user):
    response = scan()
    assert response.status_code == 403
    error = response.json()["error"]
    assert error["code"] == "scan_consent_required"
    assert error["details"] == {"version": scan_consent_service.VERSION}
    assert ai.photos == []
    assert db.scalar(text("SELECT count(*) FROM scan_results")) == 0


def test_the_agreement_is_checked_before_the_photo_is_read(scan, monkeypatch):
    """A too-large body would give 422 photo_too_large if it were read first."""
    monkeypatch.setattr(scan_routes, "MAX_BYTES", 10)
    assert scan(b"x" * 11).json()["error"]["code"] == "scan_consent_required"


def test_after_agreeing_the_scan_works(agree, scan, client, user_headers, db, app_user):
    response = agree()
    assert response.status_code == 200
    assert response.headers["cache-control"] == "no-store"
    assert response.json()["agreed"] is True and response.json()["agreed_at"]
    assert client.get("/me/scan-consent", headers=user_headers).json()["agreed"] is True
    assert scan().status_code == 201

    [row] = consents(db, app_user)
    assert row.version == scan_consent_service.VERSION and row.withdrawn_at is None


def test_agreeing_twice_keeps_the_first_agreement(agree, db, app_user):
    first = agree().json()["agreed_at"]
    assert agree().json()["agreed_at"] == first
    assert len(consents(db, app_user)) == 1


def test_one_users_agreement_does_not_cover_another(agree, scan, db):
    agree()
    assert scan(headers=other_user_headers(db)).status_code == 403


@pytest.mark.parametrize("version", [scan_consent_service.VERSION + 1, 999])
def test_agreeing_to_another_version_is_refused(agree, db, app_user, version):
    response = agree(version)
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "consent_outdated"
    assert response.json()["error"]["details"] == {"version": scan_consent_service.VERSION}
    assert consents(db, app_user) == []


@pytest.mark.parametrize("body", [{}, {"version": 0}, {"version": "one"},
                                  {"version": 1, "extra": True}])  # fmt: skip
def test_a_wrong_body_is_refused(client, user_headers, body):
    response = client.post("/me/scan-consent", json=body, headers=user_headers)
    assert response.status_code == 422


# ---------- withdrawing (choice B) ----------


def test_withdrawing_stops_new_scans_but_keeps_the_old_ones(agree, scan, client, user_headers):
    agree()
    scan_id = scan().json()["id"]

    assert client.delete("/me/scan-consent", headers=user_headers).status_code == 204
    assert client.get("/me/scan-consent", headers=user_headers).json()["agreed"] is False
    assert scan().json()["error"]["code"] == "scan_consent_required"

    # the scan already taken stays, can be opened and deleted
    [kept] = client.get("/me/scans", headers=user_headers).json()["scans"]
    assert kept["id"] == scan_id
    assert client.get(f"/me/scans/{scan_id}", headers=user_headers).status_code == 200
    assert client.delete(f"/me/scans/{scan_id}", headers=user_headers).status_code == 204


def test_withdrawing_twice_or_without_an_agreement_changes_nothing(client, user_headers, db,
                                                                   app_user):  # fmt: skip
    assert client.delete("/me/scan-consent", headers=user_headers).status_code == 204
    assert client.delete("/me/scan-consent", headers=user_headers).status_code == 204
    assert consents(db, app_user) == []


def test_agreeing_again_after_withdrawing_keeps_the_history(agree, scan, client, user_headers,
                                                            db, app_user):  # fmt: skip
    agree()
    client.delete("/me/scan-consent", headers=user_headers)
    agree()
    assert scan().status_code == 201

    old, new = consents(db, app_user)
    assert old.withdrawn_at is not None and old.withdrawn_at >= old.agreed_at
    assert new.withdrawn_at is None


# ---------- a new text version ----------


def test_a_new_text_version_asks_again(agree, scan, client, user_headers, db, app_user,
                                       monkeypatch):  # fmt: skip
    agree()
    monkeypatch.setattr(scan_consent_service, "VERSION", scan_consent_service.VERSION + 1)
    new = scan_consent_service.VERSION

    body = client.get("/me/scan-consent", headers=user_headers).json()
    assert body["agreed"] is False and body["version"] == new
    assert scan().json()["error"]["details"] == {"version": new}

    assert agree(new - 1).json()["error"]["code"] == "consent_outdated"
    assert agree(new).json()["agreed"] is True
    assert scan().status_code == 201

    old, current = consents(db, app_user)
    assert old.withdrawn_at is not None  # the old agreement was closed, not left open
    assert current.version == new and current.withdrawn_at is None


# ---------- the table ----------


def test_only_one_agreement_is_in_force_per_user(db, app_user):
    db.add(ScanConsent(user_id=app_user.id, version=1))
    db.flush()
    db.add(ScanConsent(user_id=app_user.id, version=1))
    with pytest.raises(IntegrityError, match="uq_scan_consents_one_open"):
        db.flush()


@pytest.mark.parametrize(
    ("version", "withdrawn", "constraint"),
    [(0, None, "scan_consents_version_check"),
     (1, "now() - interval '1 day'", "scan_consents_dates_check")],
)  # fmt: skip
def test_the_table_refuses_impossible_rows(db, app_user, version, withdrawn, constraint):
    with pytest.raises(IntegrityError, match=constraint):
        db.execute(
            text(
                "INSERT INTO scan_consents (user_id, version, withdrawn_at) "
                f"VALUES (:user, :version, {withdrawn or 'NULL'})"
            ),
            {"user": app_user.id, "version": version},
        )


def test_deleting_the_account_deletes_the_agreements(agree, client, user_headers, db, app_user):
    agree()
    response = client.request(
        "DELETE", "/me", json={"password": "long-enough-1"}, headers=user_headers
    )
    assert response.status_code == 204
    assert db.scalar(text("SELECT count(*) FROM scan_consents")) == 0
