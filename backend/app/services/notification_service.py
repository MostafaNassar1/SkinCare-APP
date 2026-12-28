"""Creating notifications (in-app inbox) and pushing them to the user's phones.

Two steps on purpose: notify() saves the notification inside the caller's transaction; pushing is
done AFTER the commit, so a push never announces something that was not saved:
- push_all(): sends now and waits (the scheduler, which no user is waiting for);
- push_after_response(): inside a request, sends once the answer has gone back to the phone, so the
  app never waits for Google (FastAPI BackgroundTasks).
Phones that Google no longer knows are deleted.
"""

import logging
from dataclasses import dataclass
from typing import Any

from fastapi import BackgroundTasks
from sqlalchemy.orm import Session

from app.db.session import SessionLocal
from app.models import Notification
from app.repositories import device_repository, notification_repository
from app.services import push_service
from app.services.push_service import Push, SendResult

logger = logging.getLogger("app.push")

# Where a background push opens its own database session (the request's session is closed by
# then). Tests replace it with their rolled-back session.
open_session = SessionLocal

DEFAULT_TITLES = {
    "reminder": "⏰ Reminder",
    "weather_alert": "🌤️ Today's skin forecast",
    "achievement": "🏆 New badge",
    "appointment_update": "📅 Appointment",
    "event_reminder": "📅 In 2 hours",
    "routine_paused": "🌿 Your routine changed",
}


def notify(
    db: Session,
    *,
    user_id: int,
    type: str,
    message: str,
    title: str | None = None,
    dedupe_key: str | None = None,
    details: dict[str, Any] | None = None,
) -> Notification | None:
    """Save a notification; None if this automatic notification (dedupe_key) already exists."""
    return notification_repository.create(
        db,
        user_id=user_id,
        type=type,
        title=title or DEFAULT_TITLES[type],
        message=message,
        dedupe_key=dedupe_key,
        details=details,
    )


@dataclass(frozen=True)
class PushJob:
    tokens: list[str]
    push: Push


def push_data(notification: Notification) -> dict[str, str]:
    """What the app reads when the push is tapped (FCM data values must be strings)."""
    data = {"notification_id": str(notification.id), "type": notification.type}
    if notification.appointment_id is not None:
        data["appointment_id"] = str(notification.appointment_id)
    if notification.event_id is not None:
        data["event_id"] = str(notification.event_id)
    return data


def prepare(db: Session, notifications: list[Notification]) -> list[PushJob]:
    """Everything a push needs, read while the session is open (plain values only)."""
    jobs = []
    for notification in notifications:
        tokens = [d.fcm_token for d in device_repository.list_for_user(db, notification.user_id)]
        if tokens:
            jobs.append(
                PushJob(
                    tokens,
                    Push(
                        title=notification.title or DEFAULT_TITLES[notification.type],
                        body=notification.message,
                        data=push_data(notification),
                    ),
                )
            )
    return jobs


def deliver(jobs: list[PushJob]) -> SendResult:
    result = SendResult()
    for job in jobs:
        result.add(push_service.send(job.tokens, job.push))
    return result


def push_all(db: Session, notifications: list[Notification]) -> int:
    """Push saved notifications now; returns the number of phones reached."""
    result = deliver(prepare(db, notifications))
    if result.dead_tokens:
        device_repository.delete_tokens(db, result.dead_tokens)
        db.commit()
    return result.sent


def push_after_response(
    background: BackgroundTasks, db: Session, notifications: list[Notification]
) -> None:
    """Push saved notifications once the answer has been sent to the phone."""
    jobs = prepare(db, notifications)
    if jobs:
        background.add_task(_deliver_in_background, jobs)


def _deliver_in_background(jobs: list[PushJob]) -> None:
    result = deliver(jobs)
    if not result.dead_tokens:
        return
    try:
        with open_session() as db:
            device_repository.delete_tokens(db, result.dead_tokens)
            db.commit()
    except Exception:
        logger.exception("Could not remove phones that are no longer registered")
