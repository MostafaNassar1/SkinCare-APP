import logging
from datetime import UTC, datetime, timedelta

from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.models import ScanResult, SkinConcern, User
from app.repositories import scan_repository, skin_concern_repository
from app.schemas.scan import (
    ScanConcernOut,
    ScanListOut,
    ScanOut,
    ScanPhotoOut,
    ScanSummaryOut,
    SpotOut,
    SpotsOut,
    WrinklesOut,
)
from app.services import scan_photo_storage, scan_service
from app.services.image_storage_service import ImageStorageError
from app.services.skin_ai.analyzer import get_analyzer
from app.services.skin_ai.model_files import ModelsUnavailable
from app.services.skin_ai.photo_checks import PhotoRefused

logger = logging.getLogger("app.scan")

LINK_LIFETIME = timedelta(minutes=10)
LOW_DETAIL_NOTE = (
    "Your face was a little far from the camera, so small spots may have been missed. Move closer "
    "next time for more detail."
)
DISCLAIMER = (
    "This scan points out visible skin concerns only. It can miss spots or mark something else, "
    "and it is not a medical opinion. If something worries you, see a dermatologist."
)


def photo_refused(refusal: PhotoRefused) -> AppError:
    problems = refusal.problems
    return AppError(422, "photo_refused", problems[0]["message"], {"problems": problems})


def create(db: Session, user: User, data: bytes) -> ScanOut:
    try:
        scan = scan_service.run(db, user, get_analyzer(), data)
    except PhotoRefused as refusal:
        raise photo_refused(refusal) from None
    except ModelsUnavailable as error:
        logger.error("Scans are off: %s", error)
        raise _unavailable() from None
    except ImageStorageError as error:
        logger.error("The scan photo could not be stored: %s", error)
        raise _unavailable() from None
    return _out(scan, _known(db))


def list_mine(db: Session, user: User, limit: int, before_id: int | None) -> ScanListOut:
    rows = scan_repository.list_for_user(db, user.id, limit=limit + 1, before_id=before_id)
    shown, known = rows[:limit], _known(db)
    return ScanListOut(
        scans=[ScanSummaryOut(**_summary(scan, known)) for scan in shown],
        next_before_id=shown[-1].id if len(rows) > limit else None,
    )


def get(db: Session, user: User, scan_id: int) -> ScanOut:
    scan = scan_repository.get_for_user(db, user.id, scan_id)
    if scan is None:
        raise _not_found()
    return _out(scan, _known(db))


def delete(db: Session, user: User, scan_id: int) -> None:
    """The scan is gone at once; its photo is removed from the storage within minutes."""
    if not scan_repository.delete_for_user(db, user.id, scan_id):
        raise _not_found()
    db.commit()


def _not_found() -> AppError:
    return AppError(404, "scan_not_found", "This scan does not exist.")


def _unavailable() -> AppError:
    return AppError(503, "scan_unavailable", "Scans are not available right now. Try again later.")


def _known(db: Session) -> dict[int, SkinConcern]:
    return {c.id: c for c in skin_concern_repository.list_all(db)}


def _summary(scan: ScanResult, known: dict[int, SkinConcern]) -> dict:
    raw = scan.raw_model_output or {}
    size = raw.get("photo", {})
    # whole minutes: the same link is not signed again for every request of the same minute
    expires_at = datetime.now(UTC).replace(second=0, microsecond=0) + LINK_LIFETIME
    return {
        "id": scan.id,
        "scanned_at": scan.scanned_at,
        "photo": ScanPhotoOut(
            url=scan_photo_storage.link(get_settings(), scan.image_public_id, expires_at),
            expires_at=expires_at,
            width=size.get("width", 0),
            height=size.get("height", 0),
        ),
        "concerns": [
            ScanConcernOut(
                name=known[c.skin_concern_id].name,
                display_name=known[c.skin_concern_id].display_name,
                severity=c.severity,
                source=c.detection_source,
            )
            for c in sorted(scan.concerns, key=lambda c: c.skin_concern_id)
        ],
        "low_detail": raw.get("low_detail", False),
    }


def _out(scan: ScanResult, known: dict[int, SkinConcern]) -> ScanOut:
    raw = scan.raw_model_output or {}
    summary = _summary(scan, known)
    drawn = [_spot(s, raw["photo"]) for s in raw.get("spots", []) if s["drawn"]]
    wrinkles = raw.get("wrinkles", {})
    return ScanOut(
        **summary,
        detected_spots=SpotsOut(count=len(drawn), message=_spots_message(len(drawn)), spots=drawn),
        wrinkles=WrinklesOut(
            percent=wrinkles.get("percent", 0.0), lines=wrinkles.get("lines", [])
        ),
        note=LOW_DETAIL_NOTE if summary["low_detail"] else None,
        see_dermatologist=any(c.severity == "severe" for c in scan.concerns),
        model_version=scan.model_version,
        disclaimer=DISCLAIMER,
    )


def _spot(spot: dict, photo: dict) -> SpotOut:
    x1, y1, x2, y2 = spot["box"]
    # the box in pixels: the photo is not square, so shares of its sides differ
    largest = max((x2 - x1) * photo["width"], (y2 - y1) * photo["height"])
    return SpotOut(
        x=round((x1 + x2) / 2, 4),
        y=round((y1 + y2) / 2, 4),
        radius=round(largest / 2 / photo["width"], 4),
        type=spot["shown_type"],
    )


def _spots_message(count: int) -> str:
    if count == 0:
        return "No visible spots detected in this photo."
    return f"{count} visible spot{'' if count == 1 else 's'} detected."
