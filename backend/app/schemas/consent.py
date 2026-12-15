from datetime import date, datetime

from pydantic import BaseModel, ConfigDict, Field


class ScanConsentOut(BaseModel):
    """Screen 42: the text to show and whether the user already agreed to THIS version."""

    version: int  # send it back with POST, so the agreement names the text that was shown
    title: str
    intro: str
    points: list[str]
    agreement: str
    agree_label: str
    withdraw_note: str
    agreed: bool
    agreed_at: datetime | None


class ScanConsentIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    version: int = Field(ge=1)


class PrivacySectionOut(BaseModel):
    id: str
    title: str
    points: list[str]


class PrivacyNoticeOut(BaseModel):
    version: int
    updated_on: date
    sections: list[PrivacySectionOut]
