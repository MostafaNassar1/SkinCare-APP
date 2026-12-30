"""Weather tips on the admin website (page 13): the advice inside the 11:00 skin forecast.

- A tip is switched off, never deleted. Forecasts already sent keep their own copy of the text.
- Every kind of weather keeps one active tip for any skin type: without it, a user on a hot day
  would read "A mild day" (skin_forecast_service).
"""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Admin, WeatherSkinTip
from app.repositories import skin_concern_repository, weather_tip_repository
from app.schemas.admin_daily import TipConcern, TipCreate, TipOut, TipUpdate
from app.services import audit_service, wording_service

AREA = "weather_skin_tips"
LABEL_LENGTH = 80


def _out(tip: WeatherSkinTip, concerns: dict[int, str]) -> TipOut:
    concern_id = tip.related_skin_concern_id
    return TipOut(
        id=tip.id,
        weather_condition=tip.weather_condition,
        skin_type=tip.skin_type,
        concern=TipConcern(id=concern_id, name=concerns[concern_id]) if concern_id else None,
        tip_text=tip.tip_text,
        priority=tip.priority,
        is_active=tip.is_active,
    )


def _concerns(db: Session) -> dict[int, str]:
    return {c.id: c.display_name for c in skin_concern_repository.list_all(db)}


def _check_concern(concerns: dict[int, str], concern_id: int | None) -> None:
    if concern_id is not None and concern_id not in concerns:
        raise AppError(422, "unknown_concern", "Unknown skin concern.")


def _label(text: str) -> str:
    return text if len(text) <= LABEL_LENGTH else f"{text[: LABEL_LENGTH - 1].rstrip()}…"


def _check_not_twice(db: Session, tip: WeatherSkinTip) -> None:
    if weather_tip_repository.same_exists(db, tip):
        db.rollback()
        raise AppError(
            409,
            "tip_exists",
            "There is already a tip with this text for this weather and skin type",
        )


def list_all(db: Session) -> list[TipOut]:
    concerns = _concerns(db)
    return [_out(tip, concerns) for tip in weather_tip_repository.list_all(db)]


def create(db: Session, admin: Admin, data: TipCreate) -> TipOut:
    wording_service.check(data.tip_text)
    concerns = _concerns(db)
    _check_concern(concerns, data.concern_id)
    weather_tip_repository.lock(db)
    values = data.model_dump(exclude={"concern_id"})
    tip = weather_tip_repository.add(
        db, WeatherSkinTip(**values, related_skin_concern_id=data.concern_id)
    )
    _check_not_twice(db, tip)
    audit_service.record(
        db, admin, "tip.created",
        area=AREA, target_id=tip.id, label=_label(tip.tip_text),
        after=values | {"concern": concerns.get(data.concern_id)},
    )  # fmt: skip
    db.commit()
    return _out(tip, concerns)


def update(db: Session, admin: Admin, tip_id: int, data: TipUpdate) -> TipOut:
    weather_tip_repository.lock(db)  # two admins cannot switch off the last two at once
    tip = weather_tip_repository.get(db, tip_id)
    if tip is None:
        raise AppError(404, "tip_not_found", "Tip not found")
    concerns = _concerns(db)
    label, weather = _label(tip.tip_text), tip.weather_condition

    sent = data.model_dump(exclude_unset=True)
    if "concern_id" in sent:
        sent["related_skin_concern_id"] = sent.pop("concern_id")
    before = {field: getattr(tip, field) for field in sent}
    after = {field: value for field, value in sent.items() if value != before[field]}
    if not after:
        db.rollback()  # lets go of the lock
        return _out(tip, concerns)
    before = {field: before[field] for field in after}
    wording_service.check(after.get("tip_text"))
    _check_concern(concerns, after.get("related_skin_concern_id"))

    for field, value in after.items():
        setattr(tip, field, value)
    db.flush()
    _check_not_twice(db, tip)
    if not weather_tip_repository.has_general(db, weather):
        db.rollback()
        raise AppError(
            409,
            "last_general_tip",
            "This is the last active tip for any skin type in this weather: add another one first",
        )
    for values in (before, after):
        if "related_skin_concern_id" in values:
            values["concern"] = concerns.get(values.pop("related_skin_concern_id"))
    audit_service.record(
        db, admin, "tip.updated",
        area=AREA, target_id=tip.id, label=label, before=before, after=after,
    )  # fmt: skip
    db.commit()
    return _out(tip, concerns)
