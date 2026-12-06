"""One scan: check the photo, run the models, keep a private copy of the face, save the result."""

import logging
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

import cv2
import numpy as np
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models import Achievement, Notification, ScanResult, ScanResultConcern, User
from app.repositories import scan_repository, skin_concern_repository
from app.services import (
    achievement_service,
    referral_service,
    scan_photo_storage,
    scan_rules,
)
from app.services.local_time import user_today
from app.services.skin_ai.analyzer import Analysis, Analyzer
from app.services.skin_ai.faces import crop_box
from app.services.skin_ai.photo_checks import CheckedPhoto

logger = logging.getLogger("app.scan")

JPEG_QUALITY = 90
# an upload that never became a saved scan (server stopped in between) is removed after this
ABANDONED_AFTER = timedelta(hours=1)

Area = tuple[int, int, int, int]  # left, top, right, bottom


@dataclass(frozen=True)
class NewScan:
    scan: ScanResult
    achievements: list[Achievement]  # badges earned by this scan
    notifications: list[Notification]  # saved; the caller pushes them after the answer


def run(db: Session, user: User, analyzer: Analyzer, data: bytes) -> NewScan:
    """Raises PhotoRefused, or ImageStorageError when the photo cannot be kept (nothing saved)."""
    user_id = user.id
    db.commit()  # gives the database connection back: the models take several seconds
    checked = analyzer.check_photo(data)
    analysis = analyzer.analyze(checked.photo, checked.face)
    concerns = scan_rules.find_concerns(analysis, analyzer.settings["pimples"])
    area = _kept_area(checked, analyzer.settings["wrinkles"]["margins"])
    jpeg = _jpeg(checked.photo, area)

    public_id = scan_photo_storage.new_public_id()
    scan_repository.queue_photo_deletion(db, public_id, datetime.now(UTC) + ABANDONED_AFTER)
    db.commit()
    scan_photo_storage.upload(get_settings(), jpeg, public_id)

    ids = {c.name: c.id for c in skin_concern_repository.list_all(db)}
    scan = ScanResult(
        user_id=user_id,
        image_public_id=public_id,
        model_version=analysis.model_version,
        raw_model_output=_raw(checked, analysis, area),
        concerns=[
            ScanResultConcern(
                skin_concern_id=ids[name],
                severity=concern.severity,
                confidence_score=round(min(concern.confidence, 1.0), 4),
                detection_source="photo",
            )
            for name, concern in concerns.items()
        ],
    )
    db.add(scan)
    scan_repository.keep_photo(db, public_id)
    referral_service.refresh(db, user)
    awarded = achievement_service.award_new(db, user, user_today(user))
    db.commit()
    logger.info("Scan %d done in %s s", scan.id, round(sum(analysis.seconds.values()), 1))
    return NewScan(scan, awarded.achievements, awarded.notifications)


def _kept_area(checked: CheckedPhoto, margins: dict) -> Area:
    """The face, hair line and neck: everything the models looked at, and no more."""
    height, width = checked.photo.shape[:2]
    return crop_box(checked.face, width, height, **margins)


def _jpeg(photo: np.ndarray, area: Area) -> bytes:
    """A new file from the pixels alone: no GPS position or other hidden data."""
    left, top, right, bottom = area
    ok, encoded = cv2.imencode(
        ".jpg", photo[top:bottom, left:right], [cv2.IMWRITE_JPEG_QUALITY, JPEG_QUALITY]
    )
    if not ok:
        raise RuntimeError("the photo could not be written as JPEG")
    return encoded.tobytes()


def _raw(checked: CheckedPhoto, analysis: Analysis, area: Area) -> dict:
    """What was found, with positions as shares (0-1) of the kept photo."""
    left, top, right, bottom = area
    width, height = right - left, bottom - top

    def place(x: float, y: float) -> list[float]:
        return [
            round(min(max((float(x) - left) / width, 0.0), 1.0), 4),
            round(min(max((float(y) - top) / height, 0.0), 1.0), 4),
        ]

    kept = {id(s) for s in scan_rules.real_spots(analysis)}
    spots = [
        {
            "box": place(*s.box[:2]) + place(*s.box[2:]),
            "confidence": round(s.confidence, 4),
            "counted": id(s) in kept,
            "drawn": id(s) in kept and s.shown,
            "type": s.type,
            "type_confidence": round(s.type_confidence, 4),
            "shown_type": scan_rules.sure_type(s),
        }
        for s in analysis.spots
    ]
    lines = [[place(x, y) for x, y in outline] for outline in _wrinkle_outlines(analysis)]
    return {
        "photo": {"width": width, "height": height},
        "low_detail": checked.low_detail,
        "measures": {k: round(float(v), 4) for k, v in vars(checked.measures).items()},
        "spots": spots,
        "wrinkles": {"percent": round(analysis.wrinkle_percent, 4), "lines": lines},
        "seconds": analysis.seconds,
    }


def _wrinkle_outlines(analysis: Analysis) -> list[np.ndarray]:
    """The outline of every wrinkle mark, in photo pixels (the marks are in the model's square)."""
    where = analysis.wrinkle_placement
    outlines, _ = cv2.findContours(
        analysis.wrinkle_marks.astype(np.uint8), cv2.RETR_EXTERNAL, cv2.CHAIN_APPROX_SIMPLE
    )
    back = cv2.invertAffineTransform(where.matrix)
    result = []
    for outline in outlines:
        simple = cv2.approxPolyDP(outline, 0.7, closed=True).reshape(-1, 2).astype(np.float64)
        in_crop = simple @ back[:, :2].T + back[:, 2]
        result.append(in_crop / where.shrink + [where.left, where.top])
    return result
