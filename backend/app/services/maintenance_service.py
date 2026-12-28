"""Housekeeping jobs, run by the scheduler (and by their manual commands in app/scripts/)."""

import logging
import tempfile
from datetime import UTC, datetime, timedelta
from pathlib import Path

from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.repositories import login_attempt_repository, scan_repository, user_repository
from app.services import osm_import_service, scan_photo_storage
from app.services.image_storage_service import ImageStorageError, is_configured
from app.services.osm_import_service import GEOFABRIK_LEBANON_URL, ImportResult

logger = logging.getLogger("app.maintenance")

UNVERIFIED_MAX_AGE_HOURS = 24
LOGIN_ATTEMPTS_MAX_AGE = timedelta(hours=24)  # a lock only lasts 15 minutes
PHOTOS_PER_RUN = 50
RETRY_MINUTES, RETRY_MAX_MINUTES = 5, 24 * 60


def cleanup_unverified(
    db: Session,
    *,
    max_age_hours: int = UNVERIFIED_MAX_AGE_HOURS,
    dry_run: bool = False,
    now: datetime | None = None,
) -> int:
    """Delete email sign-ups never verified after `max_age_hours` (nobody received their code,
    so they can never be used). Returns how many were (or, in a dry run, would be) deleted."""
    cutoff = (now or datetime.now(UTC)) - timedelta(hours=max_age_hours)
    if dry_run:
        return user_repository.count_never_verified(db, created_before=cutoff)
    deleted = user_repository.delete_never_verified(db, created_before=cutoff)
    db.commit()
    return deleted


def cleanup_login_attempts(db: Session, now: datetime | None = None) -> int:
    """Forget the admin login attempts that no longer matter; returns how many."""
    before = (now or datetime.now(UTC)) - LOGIN_ATTEMPTS_MAX_AGE
    deleted = login_attempt_repository.delete_older_than(db, before)
    db.commit()
    return deleted


def delete_scan_photos(db: Session, now: datetime | None = None) -> int:
    """Remove the photos of deleted scans and accounts from Cloudinary; returns how many.

    A failed one is tried again later (waiting longer each time) and never given up.
    """
    settings = get_settings()
    if not is_configured(settings):
        return 0
    now = now or datetime.now(UTC)
    deleted = 0
    for row in scan_repository.due_photo_deletions(db, now, PHOTOS_PER_RUN):
        try:
            scan_photo_storage.delete(settings, row.public_id)
        except ImageStorageError as error:
            logger.warning("A scan photo could not be deleted yet: %s", error)
            wait = min(RETRY_MINUTES * 2 ** min(row.attempts, 10), RETRY_MAX_MINUTES)
            row.attempts = min(row.attempts + 1, 1000)
            row.due_at = now + timedelta(minutes=wait)
        else:
            db.delete(row)
            deleted += 1
    db.commit()
    return deleted


def refresh_places(db: Session) -> ImportResult:
    """Download the latest Lebanon extract and refresh the clinics and pharmacies.

    Raises ImportAborted (nothing changed) if the file looks incomplete; the downloaded file is
    deleted afterwards.
    """
    with tempfile.TemporaryDirectory() as tmp:
        path = osm_import_service.download(GEOFABRIK_LEBANON_URL, Path(tmp) / "lebanon.osm.pbf")
        records = osm_import_service.read_places(path)
    result = osm_import_service.import_places(db, records)
    db.commit()
    return result
