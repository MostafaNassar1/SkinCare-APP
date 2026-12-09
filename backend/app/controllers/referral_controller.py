from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import User
from app.repositories import skin_concern_repository
from app.schemas.referral import PausedStepOut, ReferralOut, ReferralReasonOut
from app.services import referral_service

SEVERE_MESSAGE = "{concern}: the latest results suggest seeing a dermatologist."
CHANGING_SPOT_MESSAGE = (
    "A spot or mole that is unusual, changing, bleeding or not healing: have it checked by a "
    "dermatologist soon."
)
ASK_MESSAGE = (
    "We recommend pausing the treatment steps below until a dermatologist has seen your skin. Your "
    "cleanser, moisturizer and sunscreen go on. If you continue, the products may irritate the skin."
)
PAUSED_MESSAGE = "The treatment steps below are paused. You can continue them at any time."
CONTINUED_MESSAGE = "You chose to continue your treatment steps. You can still pause them."
OVER_MESSAGE = (
    "Your latest results no longer suggest a dermatologist visit. The steps below stay paused until "
    "you continue them."
)


def get(db: Session, user: User) -> ReferralOut:
    state = referral_service.state(db, user)
    names = {c.name: c.display_name for c in skin_concern_repository.list_all(db)}
    return ReferralOut(
        reasons=[
            ReferralReasonOut(
                code=code,
                message=(
                    CHANGING_SPOT_MESSAGE
                    if code == referral_service.CHANGING_SPOT
                    else SEVERE_MESSAGE.format(concern=names.get(code, code))
                ),
            )
            for code in state.reasons
        ],
        choice=state.choice,
        needs_choice=state.needs_choice,
        paused_steps=[PausedStepOut.model_validate(step) for step in state.paused],
        message=_message(state),
    )


def choose(db: Session, user: User, choice: str) -> ReferralOut:
    if not referral_service.choose(db, user, choice):
        raise AppError(409, "no_referral", "There is nothing to pause or continue.")
    db.commit()
    return get(db, user)


def _message(state: referral_service.State) -> str | None:
    if state.paused:
        if not state.reasons:
            return OVER_MESSAGE
        return ASK_MESSAGE if state.choice is None else PAUSED_MESSAGE
    # "continue" means something only while the routine has a treatment step to pause (a routine
    # saved since then has none: like a user who saved it after the referral, no card)
    if state.reasons and state.choice == "continue" and state.treatment:
        return CONTINUED_MESSAGE
    return None
