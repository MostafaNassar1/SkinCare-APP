"""Progress over time, badges after a scan, and lines only with a wrinkle concern (Step 5.5)."""

from datetime import datetime, time, timedelta

import numpy as np
import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Achievement, Notification, ScanResult, User
from app.services.local_time import user_today, user_zone
from tests.recommendations.test_save_routine import top_picks
from app.services import routine_builder_service
from tests.recommendations.conftest import add_scan
from tests.scans.conftest import analysis, spot


def past_scan(db: Session, user: User, days_ago: int, spots=0, wrinkles=0.0, low_detail=False,
              version="v1", hour=12) -> None:  # fmt: skip
    day = user_today(user) - timedelta(days=days_ago)
    db.add(
        ScanResult(
            user_id=user.id, image_public_id=f"p{days_ago}-{hour}", model_version=version,
            scanned_at=datetime.combine(day, time(hour), tzinfo=user_zone(user)),
            raw_model_output={
                "spots": [{"drawn": True}] * spots + [{"drawn": False}] * 5,
                "wrinkles": {"percent": wrinkles}, "low_detail": low_detail,
            },
        )
    )  # fmt: skip
    db.flush()


@pytest.fixture
def progress(client, user_headers):
    def get(**params):
        response = client.get("/me/scans/progress", params=params, headers=user_headers)
        assert response.status_code == 200, response.text
        assert response.headers["cache-control"] == "no-store"
        return response.json()

    return get


def days_of(db, user, spots=(), wrinkles=()):
    """One scan a day, the last value yesterday."""
    values = list(spots) or [0] * len(wrinkles)
    lines = list(wrinkles) or [0.0] * len(values)
    for i, (s, w) in enumerate(zip(values, lines, strict=True)):
        past_scan(db, user, len(values) - i, s, w)


def test_no_scans(progress):
    body = progress()
    assert body["points"] == []
    assert body["spots"]["result"] == body["wrinkles"]["result"] == "not_enough"
    assert "6 different days" in body["spots"]["message"]


@pytest.mark.parametrize(
    ("spots", "result"),
    [
        ([10, 10, 10, 6, 6, 6], "fewer"),  # 4 spots and 40%
        ([10, 10, 10, 7, 7, 7], "same"),  # 3 spots but only 30%
        ([6, 6, 6, 10, 10, 10], "more"),
        ([7, 7, 7, 10, 10, 10], "same"),
        ([2, 2, 2, 0, 0, 0], "same"),  # 100% but only 2 spots
        ([3, 3, 3, 0, 0, 0], "fewer"),
        ([50, 50, 50, 31, 31, 31], "same"),
        ([50, 50, 50, 30, 30, 30], "fewer"),
        ([10, 10, 10, 10, 10, 0], "same"),  # one lucky photo proves nothing
        ([0, 10, 10, 10, 10, 10], "same"),
        ([10, 10, 10, 0, 0, 0, 10, 10, 10], "same"),  # the start against the end
        ([10] * 5, "not_enough"),
    ],
)
def test_spot_trends(db, app_user, progress, spots, result):
    days_of(db, app_user, spots=spots)
    trend = progress()["spots"]
    assert trend["result"] == result and trend["days"] == len(spots)


@pytest.mark.parametrize(
    ("wrinkles", "result"),
    [([2.0] * 3 + [1.5] * 3, "fewer"), ([2.0] * 3 + [1.6] * 3, "same"),
     ([1.1] * 3 + [1.6] * 3, "more"), ([1.0, 1.0, 1.0, 1.0, 1.0, 4.0], "same")],
)  # fmt: skip
def test_wrinkle_trends(db, app_user, progress, wrinkles, result):
    days_of(db, app_user, wrinkles=wrinkles)
    assert progress()["wrinkles"]["result"] == result


def test_several_scans_of_one_day_are_one_day(db, app_user, progress):
    for hour in range(8, 18):
        past_scan(db, app_user, 1, spots=hour, hour=hour)
    assert progress()["spots"]["days"] == 1


def test_days_are_the_users_own_days(db, app_user, progress):
    """23:00 and 01:00 in Beirut are two days, though both may be one day in UTC."""
    past_scan(db, app_user, 2, hour=23)
    past_scan(db, app_user, 1, hour=1)
    assert progress()["spots"]["days"] == 2


def test_low_detail_and_other_models_are_shown_but_not_compared(db, app_user, progress):
    past_scan(db, app_user, 9, spots=40, low_detail=True)
    past_scan(db, app_user, 8, spots=40, version="v0")
    days_of(db, app_user, spots=[5] * 6)
    body = progress()
    assert [p["comparable"] for p in body["points"]] == [False, False] + [True] * 6
    assert body["spots"] == {
        "result": "same", "days": 6, "days_needed": 6,
        "message": "About the same visible spots as at the start of this period.",
    }  # fmt: skip


def test_old_scans_without_details_do_not_break_it(db, app_user, progress):
    add_scan(db, app_user, acne="mild")  # no raw output
    (point,) = progress()["points"]
    assert point["comparable"] is False and point["spots"] == 0


def test_points_are_oldest_first_within_the_period(db, app_user, progress):
    days_of(db, app_user, spots=[1, 2, 3])
    past_scan(db, app_user, 40, spots=9)
    assert [p["spots"] for p in progress(days=30)["points"]] == [1, 2, 3]
    assert [p["spots"] for p in progress(days=90)["points"]] == [9, 1, 2, 3]


@pytest.mark.parametrize("days", [6, 366, "x"])
def test_bad_periods(client, user_headers, days):
    response = client.get("/me/scans/progress", params={"days": days}, headers=user_headers)
    assert response.status_code == 422


def test_progress_is_private(client, db, app_user, other_headers):
    past_scan(db, app_user, 1)
    assert client.get("/me/scans/progress").status_code == 401
    assert client.get("/me/scans/progress", headers=other_headers).json()["points"] == []


def test_the_words_never_judge(db, app_user, progress):
    days_of(db, app_user, spots=[2] * 3 + [20] * 3, wrinkles=[1.0] * 3 + [3.0] * 3)
    text = str(progress()).lower()
    for word in ("worse", "better", "healthy", "cure", "disease"):
        assert word not in text


# ---------- after a scan ----------


def test_a_scan_earns_its_badge_once(scan, db):
    badge = db.scalar(
        select(Achievement)
        .where(Achievement.criteria_type == "scans_completed", Achievement.is_active)
        .order_by(Achievement.criteria_value)
    )
    earned = [[a["id"] for a in scan().json()["new_achievements"]] for _ in range(2)]
    if badge.criteria_value == 1:
        assert earned == [[badge.id], []]
    saved = db.scalars(select(Notification).where(Notification.type == "achievement")).all()
    assert len(saved) == sum(len(e) for e in earned) > 0


def test_a_severe_scan_asks_about_the_saved_treatments(scan, ai, db, app_user):
    add_scan(db, app_user, acne="moderate")
    routine_builder_service.save(db, app_user, top_picks(db, app_user))
    assert scan().json()["referral_needs_choice"] is False
    ai.result = analysis([spot()] * 80)
    assert scan().json()["referral_needs_choice"] is True


@pytest.mark.parametrize(("level", "lines"), [(None, 0), ("mild", 1)])
def test_lines_are_sent_only_with_a_wrinkle_concern(scan, ai, level, lines):
    marks = np.zeros((512, 512), bool)
    marks[200:203, 150:250] = True
    ai.result = analysis(percent=0.2 if level is None else 1.5, level=level, marks=marks)
    assert len(scan().json()["wrinkles"]["lines"]) == lines
