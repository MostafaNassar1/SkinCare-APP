"""The dashboard, the reports and the saved reports (pages 4 and 17): right totals, and no number
that could tell something about one person."""

from datetime import UTC, date, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import (
    Achievement,
    Admin,
    Appointment,
    AuditLog,
    Clinic,
    ReportTemplate,
    RoutineLog,
    User,
    UserAchievement,
    UserProfile,
)
from app.repositories import suggestion_repository
from app.services import report_service
from tests.admin.conftest import add_admin, headers
from tests.recommendations.conftest import add_scan
from tests.sample_routine import create_sample_routine

TODAY = date(2026, 12, 30)  # a Wednesday; its week starts on Monday the 28th
MONDAYS = ["2026-12-07", "2026-12-14", "2026-12-21", "2026-12-28"]
NOW = datetime(2026, 12, 30, 9, tzinfo=UTC)
LAST_WEEK = NOW - timedelta(days=7)
LONG_AGO = NOW - timedelta(days=400)
REPORTS = ("user-activity", "scan-trends", "appointments", "badges")


@pytest.fixture(autouse=True)
def frozen_today(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(report_service, "today", lambda: TODAY)


def add_users(db: Session, how_many: int, *, at: datetime = LONG_AGO) -> list[User]:
    first = db.query(User).count()
    users = [
        User(
            full_name=f"User {n}", email=f"user{n}@example.com", password_hash="x",
            email_verified=True, created_at=at, profile=UserProfile(),
        )
        for n in range(first, first + how_many)
    ]  # fmt: skip
    db.add_all(users)
    db.flush()
    return users


def scan(db: Session, user: User, at: datetime = NOW, **concerns: str) -> None:
    add_scan(db, user, **concerns).scanned_at = at
    db.flush()


def tick(db: Session, user: User, at: datetime) -> None:
    step = create_sample_routine(db, user).steps[0]
    db.add(
        RoutineLog(
            routine_step_id=step.id, user_id=user.id, log_date=at.date(), completed_at=at
        )
    )
    db.flush()


def book(db: Session, user: User, at: datetime = NOW, status: str = "scheduled") -> None:
    db.add(
        Appointment(
            user_id=user.id, requested_datetime=NOW + timedelta(days=9), status=status,
            created_at=at,
        )
    )  # fmt: skip
    db.flush()


def read(as_boss, path: str) -> dict:
    response = as_boss("GET", f"/admin/{path}")
    assert response.status_code == 200, response.text
    return response.json()


def concerns(as_boss, weeks: int = 4) -> dict[str, int | None]:
    report = read(as_boss, f"reports/scan-trends?weeks={weeks}")
    return {c["name"]: c["at_least"] for c in report["concerns"]}


def counts(weeks: list[dict], key: str = "count") -> list[int | None]:
    return [w[key] for w in weeks]


# --- weeks ---


def test_weeks_start_on_monday_and_include_this_one():
    assert [str(m) for m in report_service.mondays(TODAY, 4)] == MONDAYS
    assert report_service.mondays(date(2026, 12, 28), 1) == [date(2026, 12, 28)]
    assert report_service.mondays(date(2027, 1, 3), 1) == [date(2026, 12, 28)]  # a Sunday


def test_a_week_begins_at_midnight_in_lebanon(as_boss, db: Session):
    # 22:00 UTC on Sunday is already Monday 00:00 in Beirut (UTC+2 in winter)
    midnight = datetime(2026, 12, 27, 22, tzinfo=UTC)
    for user in add_users(db, 5):
        scan(db, user, midnight)
    for user in add_users(db, 6):
        scan(db, user, midnight - timedelta(seconds=1))

    weeks = read(as_boss, "reports/scan-trends?weeks=4")["scans_per_week"]

    assert [w["week"] for w in weeks] == MONDAYS
    assert counts(weeks) == [0, 0, 6, 5]


def test_the_first_hours_of_the_period_count(as_boss, db: Session):
    first_night = datetime(2026, 12, 6, 22, 30, tzinfo=UTC)  # Monday the 7th, 00:30 in Beirut
    for user in add_users(db, 5):
        scan(db, user, first_night, acne="mild")
    assert counts(read(as_boss, "reports/scan-trends?weeks=4")["scans_per_week"]) == [5, 0, 0, 0]
    assert concerns(as_boss)["Acne"] == 5


def test_today_is_the_date_in_lebanon(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.undo()

    class Late(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 30, 22, 30, tzinfo=UTC)

    monkeypatch.setattr(report_service, "datetime", Late)
    assert report_service.today() == date(2026, 12, 31)


# --- small groups ---


def test_the_rules_for_small_groups():
    assert [report_service.hide_small(n, n) for n in (0, 1, 4, 5, 6)] == [0, None, None, 5, 6]
    assert report_service.hide_small(40, 4) is None  # 40 scans by 4 people
    assert [report_service.at_least(n, n) for n in (0, 1, 4, 5, 9, 10, 34, 35)] == [
        None, None, None, 5, 5, 10, 30, 35,
    ]  # fmt: skip
    assert report_service.at_least(40, 4) is None


def test_scans_of_few_people_are_hidden_however_many(as_boss, db: Session):
    for user in add_users(db, 4):
        for _ in range(3):
            scan(db, user)

    assert counts(read(as_boss, "reports/scan-trends?weeks=4")["scans_per_week"]) == [0, 0, 0, None]
    assert counts(read(as_boss, "dashboard")["scans_per_week"])[-1] is None


# --- dashboard ---


def test_the_dashboard(as_boss, db: Session):
    old, new = add_users(db, 9), add_users(db, 2, at=NOW)
    for user in old[:5]:
        scan(db, user)
        scan(db, user)
    for user in old[3:7]:
        tick(db, user, NOW)
    tick(db, old[8], LAST_WEEK)  # not this week
    for user in old[:5]:
        scan(db, user, LAST_WEEK)
    for user, name in ((old[0], "My Cream"), (new[0], "my  cream"), (old[1], "Other Gel")):
        suggestion_repository.add(db, user_id=user.id, name=name, step_category="moisturize")
    suggestion_repository.add(db, user_id=old[2].id, name="Refused", step_category="cleanse")
    db.flush()
    refused = next(
        g for g in suggestion_repository.list_groups(db) if g[0].name == "Refused"
    )
    suggestion_repository.decide(db, refused, "rejected")

    body = read(as_boss, "dashboard")

    weeks = body.pop("scans_per_week")
    assert body == {
        "today": "2026-12-30",
        "users": 11,
        "new_users": 2,
        "active_users": 7,  # 5 scanned, 4 ticked, 2 of them did both
        "waiting_for_review": 2,
    }
    assert len(weeks) == 8
    assert weeks[-1]["week"] == MONDAYS[-1]
    assert counts(weeks) == [0, 0, 0, 0, 0, 0, 5, 10]


def test_the_dashboard_of_an_empty_app(as_boss):
    body = read(as_boss, "dashboard")
    assert (body["users"], body["new_users"], body["active_users"]) == (0, 0, 0)
    assert counts(body["scans_per_week"]) == [0] * 8
    assert body["waiting_for_review"] == 0


def test_few_active_users_are_hidden(as_boss, db: Session):
    for user in add_users(db, 4):
        tick(db, user, NOW)
    assert read(as_boss, "dashboard")["active_users"] is None


# --- user activity ---


def test_user_activity(as_boss, db: Session):
    users = add_users(db, 6) + add_users(db, 1, at=LAST_WEEK) + add_users(db, 3, at=NOW)
    for user in users[:6]:
        scan(db, user, LAST_WEEK)
    scan(db, users[0], LAST_WEEK)  # twice in a week = still one person
    for user in users[:2]:
        tick(db, user, NOW)

    report = read(as_boss, "reports/user-activity?weeks=4")

    assert report["users"] == 10
    assert [w["week"] for w in report["weeks"]] == MONDAYS
    assert counts(report["weeks"], "new_users") == [0, 0, 1, 3]
    assert counts(report["weeks"], "active_users") == [0, 0, 6, None]


# --- concerns ---


def test_a_person_counts_once_by_their_latest_scan(as_boss, db: Session):
    users = add_users(db, 6)
    for user in users:
        scan(db, user, LAST_WEEK, acne="mild")
        scan(db, user, NOW, acne="moderate")
    assert concerns(as_boss)["Acne"] == 5  # 6 people, 12 scans

    # two of them no longer have it in a new scan: 4 people left
    for user in users[:2]:
        scan(db, user, NOW + timedelta(hours=1), wrinkles="mild")
    assert concerns(as_boss)["Acne"] is None


def test_the_latest_scan_is_the_one_taken_last_not_saved_last(as_boss, db: Session):
    for user in add_users(db, 5):
        scan(db, user, NOW, acne="mild")
        scan(db, user, LAST_WEEK)
    assert concerns(as_boss)["Acne"] == 5


def test_one_more_scan_usually_changes_nothing(as_boss, db: Session):
    """The reason for the steps of 5: an admin who sees one person scan learns nothing."""
    users = add_users(db, 8)
    for user in users[:6]:
        scan(db, user, acne="mild")
    before = read(as_boss, "reports/scan-trends?weeks=4")
    scan(db, users[6], acne="mild")
    after = read(as_boss, "reports/scan-trends?weeks=4")

    assert before["concerns"] == after["concerns"]
    assert before["people_at_least"] == after["people_at_least"] == 5


def test_nobody_looks_the_same_as_one_person(as_boss, db: Session):
    user = add_users(db, 1)[0]
    before = read(as_boss, "reports/scan-trends?weeks=4")
    scan(db, user, acne="severe")
    after = read(as_boss, "reports/scan-trends?weeks=4")

    assert set(concerns(as_boss).values()) == {None}
    assert before["concerns"] == after["concerns"]
    assert before["people_at_least"] is after["people_at_least"] is None


def test_the_order_does_not_give_the_real_numbers_away(as_boss, db: Session):
    users = add_users(db, 12)
    for n, user in enumerate(users):
        found = {"wrinkles": "mild"}  # 12 people
        if n < 9:
            found["pustules"] = "mild"
        if n < 6:
            found["acne"] = "mild"
        scan(db, user, **found)

    # 9 and 6 both show 5+: by name, not the 9 first
    assert list(concerns(as_boss).items()) == [
        ("Wrinkles", 10), ("Acne", 5), ("Pustules", 5), ("Whiteheads", None),
    ]  # fmt: skip


def test_only_scans_of_the_period_count(as_boss, db: Session):
    for user in add_users(db, 5):
        scan(db, user, NOW - timedelta(weeks=5), acne="mild")
    assert concerns(as_boss, weeks=4)["Acne"] is None
    assert concerns(as_boss, weeks=8)["Acne"] == 5
    assert read(as_boss, "reports/scan-trends?weeks=4")["people_at_least"] is None


# --- appointments ---


def test_appointments(as_boss, db: Session):
    users = add_users(db, 7)
    for user in users:
        book(db, user)
    for user in users[:6]:
        book(db, user, LAST_WEEK, "completed")
    for user in users[:4]:
        book(db, user, LAST_WEEK, "cancelled")
        book(db, user, LONG_AGO, "completed")  # before the period

    assert read(as_boss, "reports/appointments?weeks=4") == {
        "added_per_week": [
            {"week": w, "count": n} for w, n in zip(MONDAYS, (0, 0, 10, 7), strict=True)
        ],
        # 17 - 7 - 6 = 4 would give the hidden number away: the others are rounded
        "planned_at_least": 5,
        "done_at_least": 5,
        "cancelled_at_least": None,
    }


def test_many_appointments_of_few_people_are_hidden(as_boss, db: Session):
    user = add_users(db, 1)[0]
    for _ in range(9):
        book(db, user, status="completed")
    report = read(as_boss, "reports/appointments?weeks=4")
    assert counts(report["added_per_week"])[-1] is None
    assert report["done_at_least"] is None


# --- badges ---


def test_badges(as_boss, db: Session):
    for badge in db.scalars(select(Achievement)):
        db.delete(badge)
    db.flush()
    many, few, off, nobody = (
        Achievement(title=title, criteria_type="streak_days", criteria_value=n, is_active=on)
        for title, n, on in (
            ("B many", 1, True), ("C few", 2, True), ("A off", 3, False), ("D nobody", 4, True),
        )
    )  # fmt: skip
    db.add_all([many, few, off, nobody])
    users = add_users(db, 7)

    def give(badge: Achievement, people: list[User], at: datetime) -> None:
        db.add_all(
            UserAchievement(user_id=u.id, achievement_id=badge.id, earned_at=at) for u in people
        )

    give(many, users[:5], LONG_AGO)
    give(many, users[5:], NOW)
    give(few, users[:4], NOW)
    give(off, users[:6], NOW)
    db.flush()

    assert read(as_boss, "reports/badges?weeks=4")["badges"] == [
        {"title": "B many", "is_active": True, "users": 7, "earned": None},
        {"title": "C few", "is_active": True, "users": None, "earned": None},
        {"title": "D nobody", "is_active": True, "users": 0, "earned": 0},
        {"title": "A off", "is_active": False, "users": 6, "earned": 6},
    ]


# --- the period, and who may read ---


@pytest.mark.parametrize("report", ("user-activity", "scan-trends", "appointments"))
@pytest.mark.parametrize(("query", "weeks"), [("", 8), ("?weeks=12", 12), ("?weeks=26", 26)])
def test_the_period(as_boss, report: str, query: str, weeks: int):
    body = read(as_boss, f"reports/{report}{query}")
    shown = next(body[k] for k in ("weeks", "scans_per_week", "added_per_week") if k in body)
    assert len(shown) == weeks


@pytest.mark.parametrize("weeks", ("0", "1", "5", "-8", "1000000", "x", "8.0", ""))
@pytest.mark.parametrize("report", REPORTS)
def test_other_periods_are_refused(as_boss, report: str, weeks: str):
    assert as_boss("GET", f"/admin/reports/{report}?weeks={weeks}").status_code == 422


@pytest.mark.parametrize("path", ("dashboard", *(f"reports/{r}" for r in REPORTS), "saved-reports"))
def test_who_may_read(
    client: TestClient, db: Session, moderator: Admin, user_headers: dict, path: str
):
    place = Clinic(name="A clinic", latitude=33.9, longitude=35.5, source="admin_added")
    db.add(place)
    db.flush()
    clinic = add_admin(db, "Clinic", "clinic@example.com", "moderator")
    clinic.role, clinic.clinic_id = "clinic_manager", place.id
    db.commit()
    answer = client.get(f"/admin/{path}", headers=headers(moderator))
    assert answer.status_code == 200
    assert answer.headers["Cache-Control"] == "no-store"
    assert client.get(f"/admin/{path}").status_code == 401
    assert client.get(f"/admin/{path}", headers=user_headers).status_code == 401
    assert client.get(f"/admin/{path}", headers=headers(clinic)).status_code == 403


# --- saved reports ---

SAVED = {"name": "Monthly scans", "report_type": "scan_trends", "weeks": 4}


def test_save_open_and_delete(as_boss, db: Session, boss: Admin):
    created = as_boss("POST", "/admin/saved-reports", json=SAVED)
    assert created.status_code == 201, created.text
    saved = created.json()
    assert saved == {"id": saved["id"], **SAVED}
    db.rollback()  # only what was really saved is left
    assert read(as_boss, "saved-reports") == [saved]

    path = f"/admin/saved-reports/{saved['id']}"
    assert as_boss("DELETE", path).status_code == 204
    db.rollback()
    assert read(as_boss, "saved-reports") == []
    assert as_boss("DELETE", path).json()["error"]["code"] == "saved_report_not_found"

    log = db.scalars(select(AuditLog).order_by(AuditLog.id)).all()
    choices = {"report_type": "scan_trends", "weeks": 4}
    assert [(e.action, e.admin_id, e.target_table, e.target_id) for e in log] == [
        ("report.saved", boss.id, "report_templates", saved["id"]),
        ("report.deleted", boss.id, "report_templates", saved["id"]),
    ]
    assert log[0].details == {"label": "Monthly scans", "before": {}, "after": choices}
    assert log[1].details == {"label": "Monthly scans", "before": choices, "after": {}}


def test_saved_reports_are_each_admins_own(
    client: TestClient, as_boss, db: Session, moderator: Admin
):
    mine = as_boss("POST", "/admin/saved-reports", json=SAVED).json()
    theirs = headers(moderator)

    assert client.get("/admin/saved-reports", headers=theirs).json() == []
    gone = client.delete(f"/admin/saved-reports/{mine['id']}", headers=theirs)
    assert gone.status_code == 404
    assert db.query(ReportTemplate).count() == 1
    # the same name is free for somebody else
    assert client.post("/admin/saved-reports", json=SAVED, headers=theirs).status_code == 201


def test_a_name_is_used_once(as_boss):
    for name in ("Zebra", "apple", "Mango"):
        assert as_boss("POST", "/admin/saved-reports", json=SAVED | {"name": name}).is_success
    again = as_boss("POST", "/admin/saved-reports", json=SAVED | {"name": "  MANGO "})
    assert (again.status_code, again.json()["error"]["code"]) == (409, "report_name_taken")
    assert [r["name"] for r in read(as_boss, "saved-reports")] == ["apple", "Mango", "Zebra"]


@pytest.mark.parametrize(
    "wrong",
    [
        {"name": "  "}, {"name": "x" * 101}, {"name": "a\x00b"}, {"report_type": "users"},
        {"weeks": 5}, {"weeks": None}, {"admin_id": 1},
    ],
)  # fmt: skip
def test_wrong_saved_reports_are_refused(as_boss, db: Session, wrong: dict):
    assert as_boss("POST", "/admin/saved-reports", json=SAVED | wrong).status_code == 422
    assert db.query(ReportTemplate).count() == 0
