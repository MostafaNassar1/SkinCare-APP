from datetime import UTC, datetime

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import User
from app.repositories import user_repository
from app.schemas.skin_quiz import (
    FoundConcernOut,
    QuizOptionOut,
    QuizQuestionOut,
    SkinQuizAnswers,
    SkinQuizOut,
    SkinQuizResultOut,
    SkinSummaryOut,
)
from app.services import (
    referral_service,
    routine_safety_service,
    skin_quiz_service,
    skin_summary_service,
)


def get_quiz() -> SkinQuizOut:
    """The questions and options only; the scoring weights stay on the server."""
    return SkinQuizOut(
        version=skin_quiz_service.QUIZ_VERSION,
        questions=[
            QuizQuestionOut(
                id=question.id,
                text=question.text,
                options=[QuizOptionOut(id=o.id, label=o.label) for o in question.options],
            )
            for question in skin_quiz_service.QUESTIONS
        ],
    )


def submit_answers(db: Session, user: User, data: SkinQuizAnswers) -> SkinQuizResultOut:
    """Score the quiz and save the result; taking it again replaces the previous result."""
    errors = skin_quiz_service.answer_errors(data.answers)
    if errors:
        raise AppError(422, "validation_error", "Some answers are missing or invalid", errors)

    result = skin_quiz_service.score(data.answers)
    profile = user_repository.get_or_create_profile(db, user)
    before = routine_safety_service.snapshot(db, user)
    profile.skin_type = result.skin_type
    profile.fitzpatrick_scale = result.fitzpatrick_scale
    if result.is_pregnant_or_breastfeeding is not None:
        # "prefer not to say" leaves the flag as it was (the user's decision, 2026-10-13)
        profile.is_pregnant_or_breastfeeding = result.is_pregnant_or_breastfeeding
    profile.skin_quiz_answers = {
        "version": skin_quiz_service.QUIZ_VERSION,
        "answers": data.answers,
    }
    profile.skin_quiz_completed_at = datetime.now(UTC)
    routine_safety_service.refresh(db, user, before)
    referral_service.refresh(db, user)
    db.commit()

    return SkinQuizResultOut(
        skin_type=result.skin_type,
        fitzpatrick_scale=result.fitzpatrick_scale,
        is_pregnant_or_breastfeeding=profile.is_pregnant_or_breastfeeding,
        redness=result.redness,
        dark_spots=result.dark_spots,
        severe_acne=result.severe_acne,
        changing_spot=result.changing_spot,
        completed_at=profile.skin_quiz_completed_at,
        oil_score=result.oil_score,
        dry_score=result.dry_score,
        summary=_summary_out(skin_summary_service.summarize(db, user)),
    )


def _summary_out(summary: skin_summary_service.SkinSummary) -> SkinSummaryOut:
    return SkinSummaryOut(
        skin_type_label=summary.skin_type_label,
        skin_type_description=summary.skin_type_description,
        skin_tone_label=summary.skin_tone_label,
        skin_tone_description=summary.skin_tone_description,
        concerns=[
            FoundConcernOut(name=c.name, display_name=c.display_name, severity=c.severity)
            for c in summary.concerns
        ],
        dermatologist_message=summary.dermatologist_message,
        changing_spot_warning=summary.changing_spot_warning,
    )
