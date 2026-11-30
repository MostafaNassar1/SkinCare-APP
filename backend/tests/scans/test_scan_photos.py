"""The private photos: removing them (and trying again), and what is sent to Cloudinary."""

from datetime import UTC, datetime, timedelta
from urllib.parse import parse_qs, urlparse

import cloudinary.exceptions
import cloudinary.uploader
import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import Settings
from app.models import ScanPhotoDeletion
from app.repositories import scan_repository
from app.services import scan_photo_storage
from app.services.image_storage_service import ImageStorageError
from app.services.maintenance_service import RETRY_MAX_MINUTES, delete_scan_photos

NOW = datetime(2026, 11, 30, 12, 0, tzinfo=UTC)
SETTINGS = Settings(
    cloudinary_cloud_name="cloud", cloudinary_api_key="key", cloudinary_api_secret="secret"
)
NOT_SET_UP = Settings(
    cloudinary_cloud_name="", cloudinary_api_key="", cloudinary_api_secret=""
)  # fmt: skip


def queue(db: Session, public_id: str, due: datetime = NOW) -> None:
    scan_repository.queue_photo_deletion(db, public_id, due)
    db.commit()


def waiting(db: Session) -> list[ScanPhotoDeletion]:
    return list(db.scalars(select(ScanPhotoDeletion).order_by(ScanPhotoDeletion.public_id)))


def test_due_photos_are_removed(db, storage):
    storage.photos = {"a": b"1", "b": b"2", "kept": b"3"}
    queue(db, "a")
    queue(db, "b", NOW + timedelta(minutes=1))
    assert delete_scan_photos(db, NOW) == 1
    assert set(storage.photos) == {"b", "kept"}
    assert [w.public_id for w in waiting(db)] == ["b"]
    assert delete_scan_photos(db, NOW + timedelta(minutes=1)) == 1
    assert set(storage.photos) == {"kept"} and waiting(db) == []


def test_a_failed_removal_is_tried_again_later_and_never_given_up(db, storage):
    storage.photos, storage.fail = {"a": b"1"}, True
    queue(db, "a")
    now, waits = NOW, []
    for attempt in range(1, 14):
        assert delete_scan_photos(db, now) == 0
        (row,) = waiting(db)
        assert row.attempts == attempt
        waits.append((row.due_at - now) / timedelta(minutes=1))
        assert delete_scan_photos(db, row.due_at - timedelta(seconds=1)) == 0
        now = row.due_at
    assert waits[:4] == [5, 10, 20, 40] and waits[-1] == RETRY_MAX_MINUTES
    storage.fail = False
    assert delete_scan_photos(db, now) == 1 and storage.photos == {}


def test_one_failure_does_not_stop_the_others(db, storage, monkeypatch):
    def delete(settings, public_id):
        if public_id == "a":
            raise ImageStorageError("down")

    monkeypatch.setattr(scan_photo_storage, "delete", delete)
    queue(db, "a")
    queue(db, "b")
    assert delete_scan_photos(db, NOW) == 1
    assert [w.public_id for w in waiting(db)] == ["a"]


def test_nothing_is_lost_while_the_storage_is_not_set_up(db):
    queue(db, "a")
    assert delete_scan_photos(db, NOW) == 0
    assert [(w.public_id, w.attempts) for w in waiting(db)] == [("a", 0)]


# ---------- what is sent to Cloudinary ----------


@pytest.fixture
def calls(monkeypatch) -> list[tuple]:
    seen = []

    def record(name, answer):
        def call(*args, **options):
            seen.append((name, args, options))
            return answer

        return call

    monkeypatch.setattr(cloudinary.uploader, "upload", record("upload", {}))
    monkeypatch.setattr(cloudinary.uploader, "destroy", record("destroy", {"result": "ok"}))
    return seen


def test_photos_are_uploaded_as_private(calls):
    scan_photo_storage.upload(SETTINGS, b"jpeg", "skincare-app/scans/x")
    ((_, args, options),) = calls
    assert args == (b"jpeg",) and options["public_id"] == "skincare-app/scans/x"
    assert options["type"] == "authenticated" and options["overwrite"] is False
    assert options["timeout"] > 0


def test_photos_are_removed_from_the_caches_too(calls):
    scan_photo_storage.delete(SETTINGS, "x")
    ((_, args, options),) = calls
    assert args == ("x",) and options["type"] == "authenticated" and options["invalidate"] is True


def test_a_photo_already_gone_counts_as_removed(monkeypatch):
    monkeypatch.setattr(cloudinary.uploader, "destroy", lambda *a, **k: {"result": "not found"})
    scan_photo_storage.delete(SETTINGS, "x")


def test_storage_problems(monkeypatch):
    def broken(*args, **options):
        raise cloudinary.exceptions.GeneralError("offline")

    monkeypatch.setattr(cloudinary.uploader, "upload", broken)
    monkeypatch.setattr(cloudinary.uploader, "destroy", broken)
    with pytest.raises(ImageStorageError):
        scan_photo_storage.upload(SETTINGS, b"", "x")
    with pytest.raises(ImageStorageError):
        scan_photo_storage.delete(SETTINGS, "x")
    monkeypatch.setattr(cloudinary.uploader, "destroy", lambda *a, **k: {"result": "error"})
    with pytest.raises(ImageStorageError):
        scan_photo_storage.delete(SETTINGS, "x")


def test_without_settings_nothing_is_sent(calls):
    with pytest.raises(ImageStorageError):
        scan_photo_storage.upload(NOT_SET_UP, b"", "x")
    with pytest.raises(ImageStorageError):
        scan_photo_storage.delete(NOT_SET_UP, "x")
    assert scan_photo_storage.link(NOT_SET_UP, "x", NOW) is None and calls == []


def test_the_link_is_signed_and_expires():
    link = scan_photo_storage.link(SETTINGS, "skincare-app/scans/x", NOW)
    query = parse_qs(urlparse(link).query)
    assert link.startswith("https://") and query["type"] == ["authenticated"]
    assert query["expires_at"] == [str(int(NOW.timestamp()))]
    assert len(query["signature"][0]) >= 40 and "secret" not in link


def test_names_cannot_be_guessed():
    names = {scan_photo_storage.new_public_id() for _ in range(100)}
    assert len(names) == 100
