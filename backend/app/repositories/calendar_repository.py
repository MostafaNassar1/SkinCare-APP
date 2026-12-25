from datetime import datetime

from sqlalchemy import delete, select
from sqlalchemy.orm import Session, selectinload

from app.models import CalendarEvent, User


def list_custom_between(
    db: Session, user_id: int, start: datetime, end: datetime
) -> list[CalendarEvent]:
    """The user's own events in [start, end), in time order."""
    return list(
        db.scalars(
            select(CalendarEvent)
            .where(
                CalendarEvent.user_id == user_id,
                CalendarEvent.event_type == "custom",
                CalendarEvent.event_datetime >= start,
                CalendarEvent.event_datetime < end,
            )
            .options(selectinload(CalendarEvent.clinic))
            .order_by(CalendarEvent.event_datetime, CalendarEvent.id)
        )
    )


def get_custom_for_user(db: Session, user_id: int, event_id: int) -> CalendarEvent | None:
    """Only this user's own custom event (another user's id is simply not found)."""
    return db.scalar(
        select(CalendarEvent).where(
            CalendarEvent.id == event_id,
            CalendarEvent.user_id == user_id,
            CalendarEvent.event_type == "custom",
        )
    )


def create_custom(
    db: Session,
    *,
    user_id: int,
    title: str,
    at: datetime,
    notes: str | None,
    place_id: int | None = None,
    remind: bool = False,
) -> CalendarEvent:
    event = CalendarEvent(
        user_id=user_id,
        title=title,
        event_type="custom",
        event_datetime=at,
        notes=notes,
        clinic_id=place_id,
        remind_before=remind,
    )
    db.add(event)
    db.flush()
    return event


def list_to_remind_between(
    db: Session, start: datetime, end: datetime
) -> list[tuple[CalendarEvent, User]]:
    """Personal events with a reminder, of active users, after `start` and before `end`, with
    the place and the user (for the time zone): the ones the scheduler may remind about."""
    return list(
        db.execute(
            select(CalendarEvent, User)
            .join(User, User.id == CalendarEvent.user_id)
            .where(
                CalendarEvent.event_type == "custom",
                CalendarEvent.remind_before,
                CalendarEvent.event_datetime > start,
                CalendarEvent.event_datetime < end,
                User.is_active,
            )
            .options(selectinload(CalendarEvent.clinic))
            .order_by(CalendarEvent.event_datetime, CalendarEvent.id)
        )
    )


def delete_custom(db: Session, user_id: int, event_id: int) -> None:
    db.execute(
        delete(CalendarEvent).where(
            CalendarEvent.id == event_id,
            CalendarEvent.user_id == user_id,
            CalendarEvent.event_type == "custom",
        )
    )
