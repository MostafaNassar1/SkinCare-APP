"""The dashboard and the reports of the admin website: totals only, never about one person.

Two ways of hiding a small group, both decided on the server (see services/report_service.py):
- `None` in a count = fewer than 5 users are behind it (and at least 1),
- `at_least` = rounded down to a step of 5; `None` = fewer than 5, maybe nobody.
"""

from datetime import date
from typing import Annotated, Literal

from pydantic import AfterValidator, BaseModel, BeforeValidator, ConfigDict, StringConstraints

from app.schemas.admin_content import clean_name

ReportType = Literal["user_activity", "scan_trends", "appointments", "achievement_engagement"]
Weeks = Literal[4, 8, 12, 26]
# in an address everything is text: "8" is the number 8
WeeksQuery = Annotated[
    Weeks, BeforeValidator(lambda v: {"4": 4, "8": 8, "12": 12, "26": 26}.get(v, v))
]


class WeekCount(BaseModel):
    week: date  # the Monday it starts on
    count: int | None


class DashboardOut(BaseModel):
    today: date
    users: int  # every account, as on the Users page
    new_users: int  # this week
    active_users: int | None  # this week: ticked a routine step or scanned
    scans_per_week: list[WeekCount]  # oldest first; the last one is this week
    waiting_for_review: int  # product names


class ActivityWeek(BaseModel):
    week: date
    new_users: int
    active_users: int | None


class UserActivityReport(BaseModel):
    users: int
    weeks: list[ActivityWeek]


class ConcernCount(BaseModel):
    name: str  # as shown to users
    at_least: int | None


class ScanTrendsReport(BaseModel):
    scans_per_week: list[WeekCount]
    people_at_least: int | None  # how many people scanned in the period
    concerns: list[ConcernCount]  # people, by their latest scan in the period


class AppointmentsReport(BaseModel):
    added_per_week: list[WeekCount]
    # where the appointments added in the period stand now
    planned_at_least: int | None
    done_at_least: int | None
    cancelled_at_least: int | None


class BadgeCount(BaseModel):
    title: str
    is_active: bool
    users: int | None  # everybody who has it
    earned: int | None  # earned in the period


class BadgesReport(BaseModel):
    badges: list[BadgeCount]


class SavedReportCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: Annotated[str, StringConstraints(max_length=100), AfterValidator(clean_name)]
    report_type: ReportType
    weeks: Weeks


class SavedReportOut(BaseModel):
    id: int
    name: str
    report_type: ReportType
    weeks: Weeks
