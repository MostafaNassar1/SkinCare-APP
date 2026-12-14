"""Whole journeys through the API, as the phone does them.

- Every request gets its OWN database session, as on the real server: a change somebody forgot to
  commit is lost, and the next request notices (the shared session of the other tests hides it).
- `night()`: a night passes. The clock cannot be moved, so everything stored becomes a day older.
"""

from collections.abc import Generator
from dataclasses import dataclass
from datetime import datetime, time
from zoneinfo import ZoneInfo

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Connection, text
from sqlalchemy.orm import Session

from app.core.dependencies import get_db
from app.db.session import engine
from app.main import app
from tests.auth.conftest import bearer, last_code, sign_up, verify
from tests.profile.test_skin_quiz import NORMAL
from tests.scans.conftest import ai, analysis, spot, storage

__all__ = ["ai", "storage"]  # fixtures of the scan tests, used by the journeys

BEIRUT = ZoneInfo("Asia/Beirut")  # the time zone of every new account
FAR = 1000  # days; more than any journey lasts


def new_session(connection: Connection) -> Session:
    return Session(
        bind=connection,
        join_transaction_mode="create_savepoint",
        autoflush=False,
        expire_on_commit=False,
    )


@pytest.fixture
def connection() -> Generator[Connection, None, None]:
    """Everything the test does happens in one transaction, undone at the end."""
    with engine.connect() as conn:
        transaction = conn.begin()
        yield conn
        transaction.rollback()


@pytest.fixture
def phone(connection: Connection) -> Generator[TestClient, None, None]:
    def own_session() -> Generator[Session, None, None]:
        with new_session(connection) as session:
            yield session

    app.dependency_overrides[get_db] = own_session
    with TestClient(app) as client:
        yield client
    app.dependency_overrides.clear()


@pytest.fixture
def night(connection: Connection):
    columns = connection.execute(
        text(
            "SELECT table_name, column_name, data_type FROM information_schema.columns "
            "WHERE table_schema = 'public' AND data_type IN ('date', 'timestamp with time zone') "
            "AND column_name NOT IN ('date_of_birth', 'updated_at')"
        )
    ).all()

    def older(column: str, data_type: str) -> str:
        if data_type == "date":
            return f'"{column}" = "{column}" + :days'
        # local days: a daylight-saving change must not move a time past midnight
        local = f"(\"{column}\" AT TIME ZONE 'Asia/Beirut' + make_interval(days => :days))"
        return f"\"{column}\" = {local} AT TIME ZONE 'Asia/Beirut'"

    changes: dict[str, list[str]] = {}
    for table, column, data_type in columns:
        changes.setdefault(table, []).append(older(column, data_type))

    def pass_a_night() -> None:
        # far away and back: one day at a time would meet the day before (unique dates)
        for days in (-FAR, FAR - 1):
            for table, sets in changes.items():
                connection.execute(
                    text(f'UPDATE "{table}" SET {", ".join(sets)}'), {"days": days}
                )

    return pass_a_night


@dataclass
class Person:
    """One user with their phone; every answer is checked, so a journey stops at the first error."""

    phone: TestClient
    headers: dict[str, str]
    email: str

    def call(self, method: str, path: str, expect: int = 200, **kwargs):
        response = self.phone.request(method, path, headers=self.headers, **kwargs)
        assert response.status_code == expect, (method, path, response.status_code, response.text)
        return response.json() if response.content else None

    def get(self, path: str):
        return self.call("GET", path)

    def error(self, method: str, path: str, expect: int, **kwargs) -> str:
        return self.call(method, path, expect, **kwargs)["error"]["code"]

    def quiz(self, **answers):
        return self.call("POST", "/me/skin-quiz", json={"answers": NORMAL | answers})

    def agree_to_scans(self):
        """Screen 42, as the app does it: read the agreement, accept the version shown."""
        shown = self.get("/me/scan-consent")
        if not shown["agreed"]:
            self.call("POST", "/me/scan-consent", json={"version": shown["version"]})

    def scan(self):
        self.agree_to_scans()
        return self.call("POST", "/me/scans", 201, content=b"photo")

    def top_picks(self, days_of: dict[str, list[str]] | None = None) -> list[dict]:
        """The first product of every recommended step; `days_of` changes days by step title."""
        return [
            {
                "time_of_day": s["time_of_day"],
                "mapping_id": s["mapping_id"],
                "product_id": s["products"][0]["id"],
                "days": (days_of or {}).get(s["title"]),
            }
            for s in self.get("/me/recommendations")["steps"]
        ]

    def save(self, steps: list[dict]) -> dict:
        return self.call("PUT", "/me/routine", json={"steps": steps})["day"]

    def today(self) -> list[dict]:
        day = self.get("/me/routine")
        return day["morning"] + day["evening"]

    def step(self, title: str) -> dict:
        return next(s for s in self.today() if s["title"] == title)

    def tick(self, step: dict):
        return self.call("POST", f"/me/routine/steps/{step['id']}/log")

    def refused_tick(self, step: dict) -> str:
        return self.error("POST", f"/me/routine/steps/{step['id']}/log", 409)

    def tick_all(self) -> list[str]:
        """Do today's whole routine; returns the badges earned."""
        earned = []
        for step in self.today():
            if step["scheduled"]:
                earned += [a["title"] for a in self.tick(step)["new_achievements"]]
        assert self.get("/me/routine")["complete"]
        return earned

    def streak(self) -> int:
        return self.get("/me/streak")["current_days"]

    def ingredient(self, name: str) -> int:
        return next(i["id"] for i in self.get("/ingredients") if i["name"] == name)


@pytest.fixture
def join(phone: TestClient, outbox):
    """Create an account the way the app does: sign up, read the code in the email, verify."""

    def new_person(email: str = "aya@example.com") -> Person:
        assert sign_up(phone, email=email).status_code == 201
        answer = verify(phone, last_code(outbox, email), email=email)
        assert answer.status_code == 200
        return Person(phone, bearer(answer.json()["access_token"]), email)

    return new_person


def face(spots: int = 0, pustules: int = 0, wrinkles: str | None = None):
    """What the models see: `spots` clear papules + `pustules`, and a wrinkle level."""
    found = [spot(x=500.0 + 5 * i) for i in range(spots)]
    found += [spot(x=600.0 + 40 * i, y=1500.0, type="pustule") for i in range(pustules)]
    return analysis(found, percent=1.5 if wrinkles else 0.2, level=wrinkles)


def today_at(hour: int, minute: int = 0) -> datetime:
    return datetime.combine(datetime.now(BEIRUT).date(), time(hour, minute), tzinfo=BEIRUT)
