from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from app.models.choices import DETECTION_SOURCES, SEVERITIES
from app.schemas.reference import NewAchievementOut


class ScanConcernOut(BaseModel):
    name: str
    display_name: str
    severity: Literal[SEVERITIES]
    source: Literal[DETECTION_SOURCES]


class ScanPhotoOut(BaseModel):
    """The kept copy of the face. Private: the link stops working at `expires_at`."""

    url: str | None  # None when the photo storage is not set up on this server
    expires_at: datetime
    width: int
    height: int


class SpotOut(BaseModel):
    """One dot to draw; positions are shares (0-1) of the photo's width and height."""

    x: float
    y: float
    radius: float  # share of the photo's width
    type: Literal["whitehead", "pustule"] | None  # None = no sure type


class SpotsOut(BaseModel):
    count: int
    message: str  # "3 visible spots detected." (never "all pimples")
    spots: list[SpotOut]


class WrinklesOut(BaseModel):
    percent: float  # of the face; for trends, not for judging one photo
    lines: list[list[list[float]]]  # outlines to draw (shares 0-1); none below mild


class ScanSummaryOut(BaseModel):
    id: int
    scanned_at: datetime
    photo: ScanPhotoOut
    concerns: list[ScanConcernOut]  # empty = no visible concern found in this photo
    low_detail: bool
    spot_count: int  # visible spots drawn on the photo (the list shows it)


class ScanOut(ScanSummaryOut):
    detected_spots: SpotsOut
    wrinkles: WrinklesOut
    note: str | None  # e.g. the face was far away
    see_dermatologist: bool  # a concern of this photo is severe
    dermatologist_message: str | None  # what to show then (the quiz result's same advice)
    model_version: str
    disclaimer: str


class NewScanOut(ScanOut):
    """The answer to a scan just taken."""

    new_achievements: list[NewAchievementOut]  # badges earned by it: show a celebration
    referral_needs_choice: bool  # show the pause / continue alert (GET /me/referral)


class ProgressPointOut(BaseModel):
    scan_id: int
    scanned_at: datetime
    spots: int
    wrinkle_percent: float
    comparable: bool  # False: draw it lighter (low detail or another model), not in the trend


class TrendOut(BaseModel):
    result: Literal["fewer", "more", "same", "not_enough"]
    message: str
    days: int  # different days with a comparable scan
    days_needed: int


class ScanProgressOut(BaseModel):
    """For the charts. Never judge one scan against another: use the trends' messages."""

    points: list[ProgressPointOut]  # oldest first
    spots: TrendOut
    wrinkles: TrendOut
    note: str


class ScanListOut(BaseModel):
    scans: list[ScanSummaryOut]  # newest first
    next_before_id: int | None  # give it as ?before_id= for the older ones; None = no more
