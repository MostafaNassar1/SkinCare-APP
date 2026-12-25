"""Personal events: an optional place of the map (a pharmacy too) and a reminder 2 hours before
(migration 0024, the student's request after the real-phone test, 2026-12-25)."""

from decimal import Decimal

import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.models import CalendarEvent, Clinic
from tests.calendar.test_calendar_api import calendar, create, in_days


@pytest.fixture
def pharmacy(db: Session) -> Clinic:
    place = Clinic(
        name="Pharmacie Mazen",
        category="pharmacy",
        latitude=Decimal("33.89"),
        longitude=Decimal("35.48"),
        address="Hamra, Beirut",
        osm_id="node/event-pharmacy",
    )
    db.add(place)
    db.flush()
    return place


def test_an_event_at_a_pharmacy_with_its_reminder(client: TestClient, user_headers, pharmacy):
    response = create(client, user_headers, title="Buy sunscreen", place_id=pharmacy.id)

    assert response.status_code == 201, response.text
    event = response.json()
    assert event["place"] == {"id": pharmacy.id, "name": "Pharmacie Mazen", "category": "pharmacy"}
    assert event["remind"] is True, "on unless switched off"
    [listed] = calendar(client, user_headers, in_days(3).strftime("%Y-%m"))["events"]
    assert listed["place"]["name"] == "Pharmacie Mazen" and listed["remind"] is True


def test_no_place_and_no_reminder(client: TestClient, user_headers):
    event = create(client, user_headers, remind=False).json()
    assert event["place"] is None and event["remind"] is False


def test_the_place_and_the_reminder_can_be_changed(
    client: TestClient, db: Session, user_headers, pharmacy
):
    event = create(client, user_headers).json()
    url = f"/me/calendar/events/{event['id']}"

    moved = client.patch(url, headers=user_headers, json={"place_id": pharmacy.id, "remind": False})
    assert moved.status_code == 200, moved.text
    assert moved.json()["place"]["id"] == pharmacy.id and moved.json()["remind"] is False

    # only the sent fields change; null clears the place
    cleared = client.patch(url, headers=user_headers, json={"place_id": None}).json()
    assert cleared["place"] is None and cleared["remind"] is False
    assert db.get(CalendarEvent, event["id"]).clinic_id is None


@pytest.mark.parametrize("fields", [{"remind": None}, {"remind": "often"}])
def test_invalid_reminder_edits(client: TestClient, user_headers, fields):
    event = create(client, user_headers).json()
    response = client.patch(f"/me/calendar/events/{event['id']}", headers=user_headers, json=fields)
    assert response.status_code == 422


def test_an_unknown_or_closed_place(client: TestClient, db: Session, user_headers, pharmacy):
    response = create(client, user_headers, place_id=999_999)
    assert response.status_code == 404
    assert response.json()["error"]["code"] == "place_not_found"

    pharmacy.is_active = False
    db.flush()
    assert create(client, user_headers, place_id=pharmacy.id).status_code == 404


def test_the_export_has_the_place_and_the_alarm(client: TestClient, user_headers, pharmacy):
    create(client, user_headers, title="Buy sunscreen", place_id=pharmacy.id)
    create(client, user_headers, title="No alarm", remind=False, starts_at=in_days(4).isoformat())

    lines = client.get("/me/calendar.ics", headers=user_headers).text.replace("\r\n ", "")
    lines = lines.split("\r\n")
    assert "LOCATION:Pharmacie Mazen\\, Hamra\\, Beirut" in lines
    assert lines.count("BEGIN:VALARM") == 1  # only the event with its reminder on
