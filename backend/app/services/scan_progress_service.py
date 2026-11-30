"""How the visible spots and lines change over time, said carefully (Phase 3 Step 5.5).

One scan is never compared with another: the same skin gives other numbers in another photo
(measured on changed copies of validation faces, ml/DATASETS.md: 9 times out of 10 up to about 4
drawn spots or 37%, and 0.31 points of wrinkles; real retakes vary more). So:
- one value per local day (the middle value of its scans), only comparable scans: full detail and
  the same model version as the latest one;
- the first 3 days of the period against the last 3 (middle values), so at least 6 days;
- a change is named only when it is larger than the noise.
"""

from dataclasses import dataclass
from datetime import date
from statistics import median

from app.models import ScanResult, User
from app.services.local_time import local_date

GROUP_DAYS = 3
MIN_DAYS = 2 * GROUP_DAYS
MIN_SPOT_CHANGE, MIN_SPOT_SHARE = 3, 0.40
MIN_WRINKLE_CHANGE = 0.5  # points of % of the face


@dataclass(frozen=True)
class Point:
    scan: ScanResult
    spots: int  # drawn
    wrinkle_percent: float
    comparable: bool


@dataclass(frozen=True)
class Trend:
    result: str  # fewer | more | same | not_enough
    days: int  # comparable days so far


def points(scans: list[ScanResult]) -> list[Point]:
    """`scans` oldest first."""
    latest = scans[-1].model_version if scans else None
    result = []
    for scan in scans:
        raw = scan.raw_model_output or {}
        complete = "spots" in raw and "wrinkles" in raw
        result.append(
            Point(
                scan=scan,
                spots=sum(s["drawn"] for s in raw.get("spots", [])),
                wrinkle_percent=raw.get("wrinkles", {}).get("percent", 0.0),
                comparable=(
                    complete
                    and not raw.get("low_detail", False)
                    and scan.model_version == latest
                ),
            )
        )
    return result


def spot_trend(user: User, scan_points: list[Point]) -> Trend:
    days = _by_day(user, scan_points, lambda p: p.spots)
    return _trend(days, lambda a, b: max(MIN_SPOT_CHANGE, MIN_SPOT_SHARE * max(a, b)))


def wrinkle_trend(user: User, scan_points: list[Point]) -> Trend:
    days = _by_day(user, scan_points, lambda p: p.wrinkle_percent)
    return _trend(days, lambda a, b: MIN_WRINKLE_CHANGE)


def _by_day(user: User, scan_points: list[Point], value) -> list[float]:
    days: dict[date, list[float]] = {}
    for point in scan_points:
        if point.comparable:
            days.setdefault(local_date(point.scan.scanned_at, user), []).append(value(point))
    return [median(values) for _, values in sorted(days.items())]


def _trend(days: list[float], needed) -> Trend:
    if len(days) < MIN_DAYS:
        return Trend("not_enough", len(days))
    first, last = median(days[:GROUP_DAYS]), median(days[-GROUP_DAYS:])
    change = last - first
    # rounded: 2.0 - 1.5 must be exactly 0.5, whatever the computer's fractions
    if round(abs(change) - needed(first, last), 6) < 0:
        return Trend("same", len(days))
    return Trend("more" if change > 0 else "fewer", len(days))
