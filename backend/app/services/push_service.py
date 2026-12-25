"""Sending push notifications to the user's phones.

PUSH_BACKEND=console: every push is printed in the server log instead of being sent (tests,
development without Firebase).
PUSH_BACKEND=fcm: sent through Firebase Cloud Messaging HTTP v1 (a no-cost Firebase product on the
free Spark plan). The server signs in with a service account that may ONLY send messages (role
"Firebase Cloud Messaging API Admin", key file outside the repository: FCM_CREDENTIALS_FILE), using
google-auth + requests; firebase-admin is not needed. FCM v1 takes one phone per request.

A push is a bonus: the notification is always in the in-app inbox, so a failed push is logged and
skipped, never retried and never raised. A phone that Google no longer knows (app uninstalled, data
cleared) is reported as dead so the caller deletes it. Phone tokens are never written to the log.
"""

import logging
import threading
from dataclasses import dataclass, field
from functools import lru_cache
from typing import Any, Literal, Protocol

import requests
from google.auth.transport.requests import Request as GoogleRequest
from google.oauth2 import service_account

from app.core.config import get_settings

logger = logging.getLogger("app.push")

FCM_SCOPE = "https://www.googleapis.com/auth/firebase.messaging"
SEND_URL = "https://fcm.googleapis.com/v1/projects/{project}/messages:send"
TIMEOUT_SECONDS = 10

# Android notification channels, created by the app: the user can mute each kind in Android's
# settings. An unknown type goes to "general".
CHANNELS = {
    "reminder": "reminders",
    "weather_alert": "forecast",
    "achievement": "achievements",
    "appointment_update": "appointments",
    # personal events share it (the app names it "Appointments and events")
    "event_reminder": "appointments",
}
# How long Google keeps trying a phone that is switched off: a late reminder is useless. Badges
# keep Google's default (4 weeks).
TIME_TO_LIVE = {
    "reminder": "3600s",
    "appointment_update": "7200s",
    "event_reminder": "7200s",
    "weather_alert": "21600s",
}

Outcome = Literal["sent", "dead", "failed"]


@dataclass(frozen=True)
class Push:
    title: str
    body: str
    data: dict[str, str]  # e.g. {"notification_id": "12", "type": "reminder"} for the app


@dataclass
class SendResult:
    sent: int = 0
    dead_tokens: list[str] = field(default_factory=list)

    def add(self, other: "SendResult") -> None:
        self.sent += other.sent
        self.dead_tokens += other.dead_tokens


class Sender(Protocol):
    def send_one(self, token: str, push: Push) -> Outcome: ...


def send(device_tokens: list[str], push: Push) -> SendResult:
    """Send to every phone of a user. Never raises."""
    if not device_tokens:
        return SendResult()
    if get_settings().push_backend == "console":
        logger.info(
            "Push (console mode, not sent) to %d device(s): %s | %s | %s",
            len(device_tokens),
            push.title,
            push.body,
            push.data,
        )
        return SendResult(sent=len(device_tokens))
    try:
        sender = get_sender()
    except Exception:
        logger.exception("Push is not set up: check FCM_CREDENTIALS_FILE")
        return SendResult()
    result = SendResult()
    for token in device_tokens:
        outcome = sender.send_one(token, push)
        if outcome == "sent":
            result.sent += 1
        elif outcome == "dead":
            result.dead_tokens.append(token)
    return result


def message(token: str, push: Push) -> dict[str, Any]:
    """The FCM v1 message: shown by Android itself, with the data the app needs when tapped."""
    kind = push.data.get("type", "")
    android: dict[str, Any] = {
        "priority": "high",
        "notification": {"channel_id": CHANNELS.get(kind, "general")},
    }
    if kind in TIME_TO_LIVE:
        android["ttl"] = TIME_TO_LIVE[kind]
    return {
        "token": token,
        "notification": {"title": push.title, "body": push.body},
        "data": push.data,
        "android": android,
    }


def is_dead(status: int, error: dict[str, Any]) -> bool:
    """True when Google says this phone token will never work again (checked on the real API,
    2026-12-06): 404 UNREGISTERED, a token of another Firebase project, or a token that is not a
    token at all (400 with a field violation on message.token). Any other 400 is OUR mistake and
    must not delete the user's phones."""
    details = error.get("details") or []
    codes = {d.get("errorCode") for d in details}
    if codes & {"UNREGISTERED", "SENDER_ID_MISMATCH"}:
        return True
    return status == 400 and any(
        violation.get("field") == "message.token"
        for d in details
        for violation in d.get("fieldViolations") or []
    )


class FcmSender:
    def __init__(self, project_id: str, credentials: Any, http: Any = None):
        self._url = SEND_URL.format(project=project_id)
        self._credentials = credentials
        self._http = http or requests.Session()
        # Google sign-in gets its own session, kept for the server's life: google-auth's Request
        # CLOSES the session it was given when it is thrown away (seen in google-auth 2.61), which
        # would cut the sending session under another thread every hour.
        self._token_request = GoogleRequest()
        self._lock = threading.Lock()  # requests and the scheduler send from different threads

    @classmethod
    def from_file(cls, path: str) -> "FcmSender":
        credentials = service_account.Credentials.from_service_account_file(
            path, scopes=[FCM_SCOPE]
        )
        return cls(credentials.project_id, credentials)

    def _access_token(self) -> str:
        # Google's access tokens last one hour; a new one is asked only when needed
        with self._lock:
            if not self._credentials.valid:
                self._credentials.refresh(self._token_request)
            return self._credentials.token

    def send_one(self, token: str, push: Push) -> Outcome:
        try:
            response = self._http.post(
                self._url,
                json={"message": message(token, push)},
                headers={"Authorization": f"Bearer {self._access_token()}"},
                timeout=TIMEOUT_SECONDS,
            )
        except Exception as error:  # no internet, Google unreachable, the key was revoked
            logger.warning("Push not sent (%s): %s", type(error).__name__, push.title)
            return "failed"
        if response.status_code == 200:
            return "sent"
        error = _error_of(response)
        if is_dead(response.status_code, error):
            logger.info("A phone is no longer registered for pushes: it will be removed")
            return "dead"
        logger.warning(
            "Push not sent: HTTP %d %s: %s",
            response.status_code,
            error.get("status", ""),
            push.title,
        )
        return "failed"


def _error_of(response: Any) -> dict[str, Any]:
    try:
        error = response.json().get("error")
    except Exception:  # an HTML error page from a proxy
        return {}
    return error if isinstance(error, dict) else {}


@lru_cache(maxsize=1)
def _sender_for(path: str) -> FcmSender:
    return FcmSender.from_file(path)


def get_sender() -> Sender:
    """One sender for the whole server (it keeps Google's access token for its hour)."""
    return _sender_for(get_settings().fcm_credentials_file)
