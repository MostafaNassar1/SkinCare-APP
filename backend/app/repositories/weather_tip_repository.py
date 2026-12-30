from sqlalchemy import func, select, text
from sqlalchemy.orm import Session, selectinload

from app.models import WeatherSkinTip


def list_active(db: Session) -> list[WeatherSkinTip]:
    """Every active tip with its related concern (18 rows: loaded once per scheduler run)."""
    return list(
        db.scalars(
            select(WeatherSkinTip)
            .where(WeatherSkinTip.is_active)
            .options(selectinload(WeatherSkinTip.related_skin_concern))
            .order_by(WeatherSkinTip.weather_condition, WeatherSkinTip.id)
        )
    )


# ---------- The admin website (Phase 7 Step 6) ----------


def list_all(db: Session) -> list[WeatherSkinTip]:
    """Switched off ones too, by weather; in each, the one a user gets first comes first."""
    tip = WeatherSkinTip
    return list(
        db.scalars(
            select(tip).order_by(
                tip.weather_condition, tip.skin_type.nulls_last(), tip.priority.desc(), tip.id
            )
        )
    )


def lock(db: Session) -> None:
    """Until the commit, no other admin changes a tip (the forecast still reads them)."""
    db.execute(text("LOCK TABLE weather_skin_tips IN SHARE ROW EXCLUSIVE MODE"))


def get(db: Session, tip_id: int) -> WeatherSkinTip | None:
    return db.get(WeatherSkinTip, tip_id, populate_existing=True)


def add(db: Session, tip: WeatherSkinTip) -> WeatherSkinTip:
    db.add(tip)
    db.flush()
    return tip


def same_exists(db: Session, tip: WeatherSkinTip) -> bool:
    other = WeatherSkinTip
    return db.scalar(
        select(
            select(1)
            .where(
                other.id != tip.id,
                other.weather_condition == tip.weather_condition,
                other.skin_type.is_not_distinct_from(tip.skin_type),
                func.lower(other.tip_text) == tip.tip_text.lower(),
            )
            .exists()
        )
    )


def has_general(db: Session, weather: str) -> bool:
    """An active tip for any skin type."""
    tip = WeatherSkinTip
    return db.scalar(
        select(
            select(1)
            .where(tip.weather_condition == weather, tip.skin_type.is_(None), tip.is_active)
            .exists()
        )
    )
