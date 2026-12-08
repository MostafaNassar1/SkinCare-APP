from typing import Annotated

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.controllers import reference_controller
from app.core.dependencies import get_db, reference_cache
from app.schemas.reference import SkinConcernOut, SkinTipOut, WeatherTipOut

# public, read-only lists the app displays
router = APIRouter(tags=["Reference data"], dependencies=[Depends(reference_cache)])

DB = Annotated[Session, Depends(get_db)]


@router.get("/skin-concerns", response_model=list[SkinConcernOut])
def list_skin_concerns(db: DB):
    """The 8 visible skin concerns the app knows, from the photo or the quiz (not diseases)."""
    return reference_controller.list_skin_concerns(db)


@router.get("/weather-tips", response_model=list[WeatherTipOut])
def list_weather_tips(db: DB):
    """The tips the daily skin forecast chooses from (rule-based, no AI text)."""
    return reference_controller.list_weather_tips(db)


@router.get("/skin-tips", response_model=list[SkinTipOut])
def list_skin_tips():
    """Short, general skin tips for everyone (screen 30), never about the user's own skin."""
    return reference_controller.list_skin_tips()
