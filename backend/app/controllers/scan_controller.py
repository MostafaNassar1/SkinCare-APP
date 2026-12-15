import logging
from datetime import UTC, datetime, timedelta

from fastapi import BackgroundTasks
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.models import ScanResult, SkinConcern, User
from app.repositories import scan_repository, skin_concern_repository
from app.schemas.reference import AchievementOut, NewAchievementOut
from app.schemas.scan import (
    NewScanOut,
    ProgressPointOut,
    ScanConcernOut,
    ScanListOut,
    ScanOut,
    ScanPhotoOut,
    ScanProgressOut,
    ScanSummaryOut,
    SpotOut,
    SpotsOut,
    TrendOut,
    WrinklesOut,
)
from app.services import (
    achievement_service,
    concern_explanation_service,
    notification_service,
    referral_service,
    scan_photo_storage,
    scan_progress_service,
    scan_service,
)
from app.services.image_storage_service import ImageStorageError
from app.services.skin_ai.analyzer import get_analyzer
from app.services.skin_ai.model_files import ModelsUnavailable
from app.services.skin_ai.photo_checks import PhotoRefused
from app.services.scan_progress_service import MIN_DAYS, Trend

logger = logging.getLogger("app.scan")

LINK_LIFETIME = timedelta(minutes=10)
LOW_DETAIL_NOTE = (
    "Your face was a little far from the camera, so small spots may have been missed. Move closer "
    "next time for more detail."
)
TREND_MESSAGES = {
    "fewer": "Fewer visible {what} than at the start of this period.",
    "more": "More visible {what} than at the start of this period.",
    "same": "About the same visible {what} as at the start of this period.",
    "not_enough": "Scan on at least {needed} different days to see how your visible {what} change.",
}
PROGRESS_NOTE = (
    "Light, angle and expression change the numbers from photo to photo. Take your photos at the "
    "same place, in the same light and with a relaxed face."
)
DISCLAIMER = (
    "This scan points out visible skin concerns only. It can miss spots or mark something else, "
    "and it is not a medical opinion. If something worries you, see a dermatologist."
)


def photo_refused(refusal: PhotoRefused) -> AppError:
    problems = refusal.problems
    return AppError(422, "photo_refused", problems[0]["message"], {"problems": problems})


def create(db: Session, user: User, data: bytes, background: BackgroundTasks) -> NewScanOut:
    try:
        new = scan_service.run(db, user, get_analyzer(), data)
    except PhotoRefused as refusal:
        raise photo_refused(refusal) from None
    except ModelsUnavailable as error:
        logger.error("Scans are off: %s", error)
        raise _unavailable() from None
    except ImageStorageError as error:
        logger.error("The scan photo could not be stored: %s", error)
        raise _unavailable() from None
    notification_service.push_after_response(background, db, new.notifications)
    return NewScanOut(
        **_out(new.scan, _known(db)).model_dump(),
        new_achievements=[
            NewAchievementOut(
                **AchievementOut.model_validate(a).model_dump(),
                earned_text=achievement_service.earned_text(a),
            )
            for a in new.achievements
        ],
        referral_needs_choice=referral_service.state(db, user).needs_choice,
    )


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


def get_progress(db: Session, user: User, days: int) -> ScanProgressOut:
    since = datetime.now(UTC) - timedelta(days=days)
    points = scan_progress_service.points(scan_repository.list_since(db, user.id, since))
    return ScanProgressOut(
        points=[
            ProgressPointOut(
                scan_id=p.scan.id,
                scanned_at=p.scan.scanned_at,
                spots=p.spots,
                wrinkle_percent=p.wrinkle_percent,
                comparable=p.comparable,
            )
            for p in points
        ],
        spots=_trend(scan_progress_service.spot_trend(user, points), "spots"),
        wrinkles=_trend(scan_progress_service.wrinkle_trend(user, points), "lines"),
        note=PROGRESS_NOTE,
    )


def _trend(trend: Trend, what: str) -> TrendOut:
    return TrendOut(
        result=trend.result,
        message=TREND_MESSAGES[trend.result].format(what=what, needed=MIN_DAYS),
        days=trend.days,
        days_needed=MIN_DAYS,
    )


def delete(db: Session, user: User, scan_id: int) -> None:
    """The scan is gone at once; its photo is removed from the storage within minutes."""
    if not scan_repository.delete_for_user(db, user.id, scan_id):
        raise _not_found()
    referral_service.refresh(db, user)  # the latest scan may be another one now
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
        "spot_count": sum(1 for s in raw.get("spots", []) if s["drawn"]),
    }


def _out(scan: ScanResult, known: dict[int, SkinConcern]) -> ScanOut:
    raw = scan.raw_model_output or {}
    summary = _summary(scan, known)
    drawn = [_spot(s, raw["photo"]) for s in raw.get("spots", []) if s["drawn"]]
    wrinkles = raw.get("wrinkles", {})
    found_wrinkles = any(c.name == "wrinkles" for c in summary["concerns"])
    severe = any(c.severity == "severe" for c in scan.concerns)
    return ScanOut(
        **summary,
        detected_spots=SpotsOut(count=len(drawn), message=_spots_message(len(drawn)), spots=drawn),
        wrinkles=WrinklesOut(
            percent=wrinkles.get("percent", 0.0),
            # never a line beside "no wrinkles found"
            lines=wrinkles.get("lines", []) if found_wrinkles else [],
        ),
        note=LOW_DETAIL_NOTE if summary["low_detail"] else None,
        see_dermatologist=severe,
        dermatologist_message=concern_explanation_service.SEVERE_ADVICE if severe else None,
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
