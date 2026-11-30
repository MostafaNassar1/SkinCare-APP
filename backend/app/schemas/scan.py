from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from app.models.choices import DETECTION_SOURCES, SEVERITIES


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
    lines: list[list[list[float]]]  # outlines to draw: [[x, y], ...], shares (0-1) of the photo


class ScanSummaryOut(BaseModel):
    id: int
    scanned_at: datetime
    photo: ScanPhotoOut
    concerns: list[ScanConcernOut]  # empty = no visible concern found in this photo
    low_detail: bool


class ScanOut(ScanSummaryOut):
    detected_spots: SpotsOut
    wrinkles: WrinklesOut
    note: str | None  # e.g. the face was far away
    see_dermatologist: bool  # a concern of this photo is severe
    model_version: str
    disclaimer: str


class ScanListOut(BaseModel):
    scans: list[ScanSummaryOut]  # newest first
    next_before_id: int | None  # give it as ?before_id= for the older ones; None = no more
