"""Treatment steps after a dermatologist referral (decided with the student, 2026-11-30).

A NEW reason (a concern that became severe, or a changing spot reported in the quiz) pauses the
treatment steps of the saved routine that the rules engine would no longer propose for it, and the
app asks the user: pause (recommended) or continue. Until they answer, the steps stay paused.
- A step paused because its product is unsafe (routine_safety_service) is not touched here.
- Paused steps cannot be ticked, are not reminded and do not count for the streak; cleanse,
  moisturize and sunscreen always go on.
- The same reason never asks twice while it lasts; one that disappeared and came back is new.
- When every reason has disappeared the steps stay paused until the user continues (one good photo
  must not restart a treatment by itself). Saving a routine starts afresh: the rules engine only
  proposes what is still advised.

`refresh` is called whenever the concerns may have changed: scan, deleted scan, skin quiz, saved
routine. The caller commits.
"""

from dataclasses import dataclass
from datetime import UTC, datetime

from sqlalchemy.orm import Session

from app.models import Referral, RoutineStep, User
from app.repositories import referral_repository, routine_pause_repository
from app.services import concern_service, skin_quiz_service
from app.services.local_time import user_today
from app.services.recommendation_service import SEVERE_ACNE_HOLDS

REFERRAL = "referral"
CHANGING_SPOT = "changing_spot"
# the concerns whose treatment a reason stops (the same rules as recommendation_service)
STOPS = {"acne": ("acne", *SEVERE_ACNE_HOLDS), CHANGING_SPOT: ("dark_spots",)}


@dataclass(frozen=True)
class State:
    reasons: list[str]
    choice: str | None  # pause | continue | None (not answered yet)
    paused: list[RoutineStep]
    # the routine's treatment steps the reasons apply to (what "pause" would stop); none after a
    # routine saved since then, as the rules engine no longer proposes them
    treatment: list[RoutineStep]

    @property
    def needs_choice(self) -> bool:
        return self.choice is None and bool(self.paused)


def current_reasons(db: Session, user: User) -> set[str]:
    concerns = concern_service.current_concerns(db, user).concerns
    reasons = {name for name, severity in concerns.items() if severity == "severe"}
    profile = user.profile
    if profile and skin_quiz_service.changing_spot_from_saved(profile.skin_quiz_answers):
        reasons.add(CHANGING_SPOT)
    return reasons


def refresh(db: Session, user: User) -> None:
    db.flush()  # the new scan or quiz answers must be visible to the queries
    reasons = current_reasons(db, user)
    if not reasons and referral_repository.get(db, user.id) is None:
        return
    referral = referral_repository.get_locked(db, user.id)
    new = reasons - set(referral.reasons)
    if new:
        referral.choice = None
        referral.asked_at = datetime.now(UTC)
        _pause(db, user, new)
    referral.reasons = sorted(reasons)
    db.flush()


def state(db: Session, user: User) -> State:
    referral = referral_repository.get(db, user.id)
    return State(
        reasons=list(referral.reasons) if referral else [],
        choice=referral.choice if referral else None,
        paused=_paused_steps(db, user),
        treatment=referral_repository.treatment_steps(
            db, user.id, _stopped(referral.reasons if referral else [])
        ),
    )


def choose(db: Session, user: User, choice: str) -> bool:
    """False when there is nothing to choose about (no reason and nothing paused)."""
    if not state(db, user).reasons and not _paused_steps(db, user):
        return False
    referral = referral_repository.get_locked(db, user.id)
    if choice == "pause":
        _pause(db, user, set(referral.reasons))
    else:
        today = user_today(user)
        for step in _paused_steps(db, user):
            routine_pause_repository.resume(step, today, REFERRAL)
    _answer(referral, choice)
    db.flush()
    return True


def _paused_steps(db: Session, user: User) -> list[RoutineStep]:
    return routine_pause_repository.paused_steps(db, user.id, REFERRAL)


def _stopped(reasons) -> set[str]:
    """The concerns whose treatment these reasons stop."""
    return {name for reason in reasons for name in STOPS.get(reason, (reason,))}


def _pause(db: Session, user: User, reasons: set[str]) -> None:
    today = user_today(user)
    for step in referral_repository.treatment_steps(db, user.id, _stopped(reasons)):
        routine_pause_repository.pause(step, today, REFERRAL)
    db.flush()


def _answer(referral: Referral, choice: str) -> None:
    referral.choice = choice
    referral.decided_at = datetime.now(UTC)
