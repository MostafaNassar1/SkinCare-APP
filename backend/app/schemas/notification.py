from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict

from app.models.choices import NOTIFICATION_TYPES


class NotificationOut(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    # reminder / weather_alert / achievement / appointment_update / event_reminder /
    # routine_paused (an admin's change made a product unsafe: GET /me/routine/paused says why)
    type: Literal[NOTIFICATION_TYPES]
    title: str | None
    message: str
    is_read: bool
    sent_at: datetime
    # an appointment reminder: the appointment a tap opens (null otherwise)
    appointment_id: int | None = None
    # a personal event reminder: the event a tap opens (null otherwise)
    event_id: int | None = None


class NotificationListOut(BaseModel):
    unread_count: int  # for the badge on the bell icon
    notifications: list[NotificationOut]  # newest first
    next_before_id: int | None  # pass as ?before_id= to load older ones; None = no more


class UnreadCountOut(BaseModel):
    unread_count: int
