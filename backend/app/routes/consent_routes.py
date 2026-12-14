from typing import Annotated

from fastapi import APIRouter, Depends, Response, status
from sqlalchemy.orm import Session

from app.controllers import consent_controller
from app.core.dependencies import CurrentUser, get_db, reference_cache
from app.schemas.consent import PrivacyNoticeOut, ScanConsentIn, ScanConsentOut

DB = Annotated[Session, Depends(get_db)]


def personal_answer(response: Response) -> None:
    response.headers["Cache-Control"] = "no-store"


router = APIRouter(
    prefix="/me/scan-consent", tags=["Scans"], dependencies=[Depends(personal_answer)]
)
# public: the notice can be read before signing up
privacy_router = APIRouter(tags=["Reference data"])


@router.get("", response_model=ScanConsentOut)
def get_scan_consent(user: CurrentUser, db: DB):
    """The agreement shown before the first scan (screen 42) and whether the user accepted the
    current version. `agreed` false = show it; POST /me/scans answers 403 `scan_consent_required`."""
    return consent_controller.get_scan_consent(db, user)


@router.post("", response_model=ScanConsentOut)
def agree(body: ScanConsentIn, user: CurrentUser, db: DB):
    """Records the agreement to the `version` the app showed (who, when, which text). 409
    `consent_outdated` when that text is no longer the current one: show the new one."""
    return consent_controller.agree(db, user, body.version)


@router.delete("", status_code=status.HTTP_204_NO_CONTENT)
def withdraw(user: CurrentUser, db: DB) -> None:
    """Withdraws the agreement: no new scans. Scans already taken stay until the user deletes
    them. Withdrawing twice changes nothing."""
    consent_controller.withdraw(db, user)


@privacy_router.get(
    "/privacy-notice",
    response_model=PrivacyNoticeOut,
    dependencies=[Depends(reference_cache)],
)
def privacy_notice():
    """What the app keeps, why, who handles it and the user's choices (public, cached)."""
    return consent_controller.privacy_notice()
