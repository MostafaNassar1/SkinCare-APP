from datetime import date

from pydantic import BaseModel

from app.schemas.notification import NotificationOut


class ForecastWeatherOut(BaseModel):
    """Today's forecast in parts, for "Today's skin forecast" (screen 29)."""

    temp_max: int  # °C, rounded
    temp_min: int
    humidity: int  # %
    uv_index: int  # WHO UV index (whole number)
    uv_level: str  # WHO words: low / moderate / high / very high / extreme
    wind_max: int  # km/h
    air_quality: int | None  # European AQI; None when the air-quality service did not answer
    air_level: str | None  # EEA words: good / fair / moderate / poor / very poor / extremely poor
    conditions: list[str]  # e.g. ["humid", "high_uv"]
    headline: str  # e.g. "Humid and strong sun"; "A mild day"
    tip: str  # the advice for this user's skin
    sunscreen: str | None  # the sunscreen line when UV is 3 or more (and the tip is not about sun)


class SkinForecastOut(BaseModel):
    date: date  # the user's today
    enabled: bool  # the 11:00 push is switched on
    has_location: bool  # without a location there is no local weather (PUT /me/location)
    forecast: NotificationOut | None  # None until today's forecast was made at 11:00
    # the same forecast in parts; None before 11:00, and for a forecast saved before migration 0021
    weather: ForecastWeatherOut | None
    attribution: str  # Open-Meteo's licence asks for it wherever their data is shown
