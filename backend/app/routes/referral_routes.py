from typing import Annotated

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.controllers import referral_controller
from app.core.dependencies import CurrentUser, get_db
from app.schemas.referral import ReferralIn, ReferralOut

router = APIRouter(prefix="/me/referral", tags=["Referral"])

DB = Annotated[Session, Depends(get_db)]


@router.get("", response_model=ReferralOut)
def get_referral(user: CurrentUser, db: DB):
    """Whether the user should see a dermatologist, and the treatment steps paused for it. Ask for
    it after a scan, after the quiz and when the app opens; `needs_choice` = show the alert."""
    return referral_controller.get(db, user)


@router.put("", response_model=ReferralOut)
def choose(body: ReferralIn, user: CurrentUser, db: DB):
    """Pause (recommended) or continue the treatment steps; can be changed at any time. 409
    `no_referral` when there is nothing to choose about."""
    return referral_controller.choose(db, user, body.choice)
