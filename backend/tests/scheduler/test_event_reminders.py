"""Personal event reminders: 2 hours before, once (migration 0024, real-phone test 2026-12-25)."""

from datetime import datetime, timedelta
from decimal import Decimal

import pytest
from sqlalchemy.orm import Session

from app.models import CalendarEvent, Clinic, User
from app.services import notification_service
from app.services.scheduler_service import run_due
from tests.scheduler.conftest import beirut, saved

AT = beirut(20, 16, 30)  # Tuesday 20 October, 4:30 PM in Beirut


@pytest.fixture
def pharmacy(db: Session) -> Clinic:
    place = Clinic(
        name="Pharmacie Mazen",
        category="pharmacy",
        latitude=Decimal("33.89"),
        longitude=Decimal("35.48"),
        osm_id="node/scheduler-pharmacy",
    )
    db.add(place)
    db.flush()
    return place


def add_event(
    db: Session,
    user: User,
    *,
    place: Clinic | None = None,
    remind: bool = True,
    created_at: datetime = AT - timedelta(days=3),
    title: str = "Buy sunscreen",
) -> CalendarEvent:
    event = CalendarEvent(
        user_id=user.id,
        title=title,
        event_type="custom",
        event_datetime=AT,
        clinic_id=None if place is None else place.id,
        remind_before=remind,
        created_at=created_at,
    )
    db.add(event)
    db.flush()
    return event


def test_two_hours_before_with_the_place(db: Session, app_user, pharmacy):
    event = add_event(db, app_user, place=pharmacy)

    summary = run_due(db, AT - timedelta(hours=1, minutes=58))

    assert summary.event_reminders == 1
    [reminder] = saved(db, app_user)
    assert reminder.type == "event_reminder"
    assert reminder.title == "📅 In 2 hours"
    assert reminder.message == "Buy sunscreen at Pharmacie Mazen, today at 4:30 PM."
    assert reminder.event_id == event.id  # a tap opens this event
    assert notification_service.push_data(reminder)["event_id"] == str(event.id)


def test_without_a_place(db: Session, app_user):
    add_event(db, app_user, title="Patch test")
    run_due(db, AT - timedelta(hours=1))
    [reminder] = saved(db, app_user)
    assert reminder.message == "Patch test, today at 4:30 PM."


def test_sent_once_and_only_in_the_last_2_hours(db: Session, app_user):
    add_event(db, app_user)
    counts = [run_due(db, AT - timedelta(hours=h)).event_reminders for h in (5, 2.5, 1.9, 1, 0.1)]
    assert counts == [0, 0, 1, 0, 0]


def test_a_moved_event_is_reminded_again(db: Session, app_user):
    event = add_event(db, app_user)
    run_due(db, AT - timedelta(hours=1))
    event.event_datetime = AT + timedelta(hours=3)
    db.flush()
    run_due(db, AT + timedelta(hours=1, minutes=30))
    assert len(saved(db, app_user)) == 2


def test_no_reminder_when_switched_off_or_added_late(db: Session, app_user):
    add_event(db, app_user, remind=False)
    add_event(db, app_user, created_at=AT - timedelta(hours=1), title="Added an hour before")
    assert run_due(db, AT - timedelta(minutes=30)).event_reminders == 0


def test_a_disabled_account_gets_nothing(db: Session, app_user):
    add_event(db, app_user)
    app_user.is_active = False
    db.flush()
    assert run_due(db, AT - timedelta(hours=1)).event_reminders == 0


def test_an_appointment_type_event_is_never_reminded_twice(db: Session, app_user):
    """Only the user's own ("custom") events: appointments have their own reminders."""
    from app.models import Appointment

    appointment = Appointment(user_id=app_user.id, requested_datetime=AT)
    db.add(appointment)
    db.flush()
    db.add(
        CalendarEvent(
            user_id=app_user.id,
            title="Appointment",
            event_type="appointment",
            event_datetime=AT,
            appointment_id=appointment.id,
            remind_before=True,
        )
    )
    db.flush()
    assert run_due(db, AT - timedelta(hours=1)).event_reminders == 0
