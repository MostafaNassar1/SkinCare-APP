"""The user's current concerns, decided by the SERVER (the student's decision, 2026-10-29).

The routine is built from the latest face scan + the skin quiz, never from a list sent by the
phone (it could claim concerns the scan did not find). Quiz concerns (no reliable photo data):
- skin type oily -> oiliness, dry -> dryness, combination -> oiliness (its oily zone is the part
  that needs care), all mild; normal and sensitive add none (sensitive turns on the gentle-product
  filter instead). Redness comes from the quiz v2 redness question (mild / moderate / severe).
- quiz v3: dark spots from the dark patches question; severe acne from the severe acne question.
When the scan and the quiz report the same concern, the more severe answer wins; `sources` keeps
both (the app shows where a concern came from, screen 19).
"""

from dataclasses import dataclass, field

from sqlalchemy.orm import Session

from app.models import User
from app.repositories import scan_repository, skin_concern_repository
from app.services import skin_quiz_service
from app.services.recommendation_service import SEVERITY_LEVEL

SKIN_TYPE_CONCERNS = {"oily": "oiliness", "dry": "dryness", "combination": "oiliness"}


@dataclass(frozen=True)
class CurrentConcerns:
    scan_result_id: int | None  # the scan the routine is based on (None before the first scan)
    concerns: dict[str, str]  # concern name -> severity
    # concern name -> who reported it, in this order: "photo" (latest scan), "quiz"
    sources: dict[str, list[str]] = field(default_factory=dict)


def current_concerns(db: Session, user: User) -> CurrentConcerns:
    scan_result_id, concerns = scan_repository.latest_scan_concerns(db, user.id)
    concerns = dict(concerns)
    sources = {name: ["photo"] for name in concerns}
    for name, severity in quiz_concerns(user).items():
        sources.setdefault(name, []).append("quiz")
        if SEVERITY_LEVEL[severity] > SEVERITY_LEVEL.get(concerns.get(name), -1):
            concerns[name] = severity
    return CurrentConcerns(scan_result_id=scan_result_id, concerns=concerns, sources=sources)


def current_concern_ids(db: Session, user: User) -> set[int]:
    """For the daily forecast: its tips must also know the concerns that come from the quiz."""
    return skin_concern_repository.ids_by_name(db, set(current_concerns(db, user).concerns))


def quiz_concerns(user: User) -> dict[str, str]:
    profile = user.profile
    if profile is None:
        return {}
    concerns = {}
    concern = SKIN_TYPE_CONCERNS.get(profile.skin_type)
    if concern:
        concerns[concern] = "mild"
    saved = profile.skin_quiz_answers
    redness = skin_quiz_service.redness_from_saved(saved)
    if redness:
        concerns["redness"] = redness
    dark_spots = skin_quiz_service.dark_spots_from_saved(saved)
    if dark_spots:
        concerns["dark_spots"] = dark_spots
    if skin_quiz_service.severe_acne_from_saved(saved):
        concerns["acne"] = "severe"
    return concerns
