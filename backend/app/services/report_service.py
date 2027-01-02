"""The only way a count leaves the server for the dashboard and the reports.

Rules (the student's decisions, 2027-01-02):
- fewer than 5 people behind a number: the number is not sent (`hide_small`);
- skin concerns are health information, so an exact number is never sent, not even to a super
  admin: 34 -> 35 after one person's scan would tell what that person has. They are rounded down
  to a step of 5 (`at_least`), and nobody looks the same as 1 to 4 people;
- a person counts once, by their latest scan in the period.

`at_least` is also used where a hidden number could be found by subtracting the others.
Weeks start on Monday in Lebanon's time; the last one is the week we are in.
"""

from datetime import UTC, date, datetime, time, timedelta
from zoneinfo import ZoneInfo

from app.repositories.report_repository import NOBODY, Count
from app.schemas.admin_reports import WeekCount
from app.services.safety_change_service import SMALL_GROUP

ZONE = "Asia/Beirut"


def today() -> date:
    return datetime.now(UTC).astimezone(ZoneInfo(ZONE)).date()


def mondays(today: date, weeks: int) -> list[date]:
    """The Mondays of the last `weeks` weeks, oldest first, this week included."""
    this_week = today - timedelta(days=today.weekday())
    return [this_week - timedelta(weeks=n) for n in reversed(range(weeks))]


def start_of(day: date) -> datetime:
    return datetime.combine(day, time(), ZoneInfo(ZONE))


def hide_small(number: int, people: int) -> int | None:
    return None if 0 < people < SMALL_GROUP else number


def at_least(number: int, people: int) -> int | None:
    return None if people < SMALL_GROUP else number - number % SMALL_GROUP


def by_week(weeks: list[date], counts: dict[date, Count]) -> list[WeekCount]:
    return [WeekCount(week=w, count=hide_small(*counts.get(w, NOBODY))) for w in weeks]
