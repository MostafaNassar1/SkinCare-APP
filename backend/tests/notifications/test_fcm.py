"""Real sending through Firebase Cloud Messaging (Phase 4 Step 8), with Google replaced by fakes."""

import asyncio
import json
import logging

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi import BackgroundTasks
from google.auth.transport.requests import Request as GoogleRequest
from pydantic import ValidationError
from sqlalchemy.orm import Session

from app.core.config import Settings
from app.models import Notification, User, UserDevice
from app.services import notification_service, push_service
from app.services.push_service import FcmSender, Push, is_dead, message
from tests.push_fake import FakeFcm

PHONE_1 = "phone-1-" + "x" * 30
PHONE_2 = "phone-2-" + "x" * 30
REMINDER = Push("⏰ Reminder", "Time for your evening routine", {"notification_id": "7", "type": "reminder"})


# ---------- The message Google receives ----------


def test_the_message_has_the_text_the_data_and_the_android_channel():
    sent = message(PHONE_1, REMINDER)

    assert sent == {
        "token": PHONE_1,
        "notification": {"title": "⏰ Reminder", "body": "Time for your evening routine"},
        "data": {"notification_id": "7", "type": "reminder"},
        "android": {
            "priority": "high",
            "notification": {"channel_id": "reminders"},
            "ttl": "3600s",  # a reminder that arrives hours late is useless
        },
    }


@pytest.mark.parametrize(
    ("kind", "channel", "ttl"),
    [
        ("weather_alert", "forecast", "21600s"),
        ("appointment_update", "appointments", "7200s"),
        ("achievement", "achievements", None),  # a badge is still news later
        ("something_new", "general", None),
    ],
)
def test_each_kind_has_its_own_channel(kind, channel, ttl):
    android = message(PHONE_1, Push("t", "b", {"type": kind}))["android"]

    assert android["notification"]["channel_id"] == channel
    assert android.get("ttl") == ttl


# ---------- Which errors mean "this phone is gone" (Google's real answers, 2026-12-06) ----------

UNREGISTERED = {
    "status": "NOT_FOUND",
    "details": [{"@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", "errorCode": "UNREGISTERED"}],
}
NOT_A_TOKEN = {
    "status": "INVALID_ARGUMENT",
    "details": [
        {"@type": "type.googleapis.com/google.firebase.fcm.v1.FcmError", "errorCode": "INVALID_ARGUMENT"},
        {
            "@type": "type.googleapis.com/google.rpc.BadRequest",
            "fieldViolations": [{"field": "message.token", "description": "not a valid token"}],
        },
    ],
}
OUR_MISTAKE = {
    "status": "INVALID_ARGUMENT",
    "details": [
        {"errorCode": "INVALID_ARGUMENT"},
        {"fieldViolations": [{"field": "message.android.ttl", "description": "bad"}]},
    ],
}


@pytest.mark.parametrize(
    ("status", "error", "dead"),
    [
        (404, UNREGISTERED, True),
        (400, NOT_A_TOKEN, True),
        (403, {"details": [{"errorCode": "SENDER_ID_MISMATCH"}]}, True),
        (400, OUR_MISTAKE, False),  # never delete the user's phones because of our own bug
        (401, {"status": "UNAUTHENTICATED"}, False),
        (403, {"status": "PERMISSION_DENIED"}, False),
        (429, {"details": [{"errorCode": "QUOTA_EXCEEDED"}]}, False),
        (503, {"details": [{"errorCode": "UNAVAILABLE"}]}, False),
        (500, {}, False),
    ],
)
def test_only_a_gone_phone_is_called_dead(status, error, dead):
    assert is_dead(status, error) is dead


# ---------- The sender (HTTP and Google sign-in replaced) ----------


class FakeResponse:
    def __init__(self, status: int, body: object):
        self.status_code = status
        self._body = body

    def json(self):
        if isinstance(self._body, str):
            raise ValueError("not JSON")
        return self._body


class FakeHttp:
    def __init__(self, *answers):
        self.answers = list(answers)
        self.requests: list[dict] = []
        self.closed = False

    def close(self):
        self.closed = True

    def post(self, url, json, headers, timeout):
        self.requests.append({"url": url, "json": json, "headers": headers, "timeout": timeout})
        answer = self.answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        return answer


class FakeCredentials:
    def __init__(self):
        self.valid = False
        self.token = None
        self.refreshes = 0

    def refresh(self, request):
        assert isinstance(request, GoogleRequest)
        self.refreshes += 1
        self.token = f"access-{self.refreshes}"
        self.valid = True


def sender(*answers) -> tuple[FcmSender, FakeHttp, FakeCredentials]:
    http, credentials = FakeHttp(*answers), FakeCredentials()
    return FcmSender("skincare-test", credentials, http), http, credentials


def test_a_push_is_posted_to_the_project_with_an_access_token():
    fcm, http, _ = sender(FakeResponse(200, {"name": "projects/x/messages/1"}))

    assert fcm.send_one(PHONE_1, REMINDER) == "sent"
    request = http.requests[0]
    assert request["url"] == "https://fcm.googleapis.com/v1/projects/skincare-test/messages:send"
    assert request["headers"] == {"Authorization": "Bearer access-1"}
    assert request["json"] == {"message": message(PHONE_1, REMINDER)}
    assert request["timeout"] == 10


def test_the_access_token_is_reused_until_it_expires():
    fcm, http, credentials = sender(*[FakeResponse(200, {})] * 3)

    fcm.send_one(PHONE_1, REMINDER)
    fcm.send_one(PHONE_2, REMINDER)
    credentials.valid = False  # an hour later
    fcm.send_one(PHONE_1, REMINDER)

    assert credentials.refreshes == 2
    assert http.closed is False  # renewing the token never closes the sending session
    assert [r["headers"]["Authorization"] for r in http.requests] == [
        "Bearer access-1",
        "Bearer access-1",
        "Bearer access-2",
    ]


@pytest.mark.parametrize(
    ("answer", "outcome"),
    [
        (FakeResponse(404, {"error": UNREGISTERED}), "dead"),
        (FakeResponse(400, {"error": NOT_A_TOKEN}), "dead"),
        (FakeResponse(503, {"error": {"status": "UNAVAILABLE"}}), "failed"),
        (FakeResponse(502, "<html>Bad gateway</html>"), "failed"),
        (ConnectionError("no internet"), "failed"),
    ],
)
def test_failures_never_raise(answer, outcome):
    fcm, _, _ = sender(answer)
    assert fcm.send_one(PHONE_1, REMINDER) == outcome


def test_phone_tokens_never_reach_the_log(caplog):
    fcm, _, _ = sender(
        FakeResponse(404, {"error": UNREGISTERED}),
        FakeResponse(503, {"error": {"status": "UNAVAILABLE"}}),
        ConnectionError(f"failed for {PHONE_1}"),
    )
    with caplog.at_level(logging.INFO, logger="app.push"):
        for _ in range(3):
            fcm.send_one(PHONE_1, REMINDER)

    assert "Push not sent: HTTP 503 UNAVAILABLE" in caplog.text
    assert PHONE_1 not in caplog.text


def test_the_sender_reads_the_project_from_the_key_file(tmp_path):
    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    pem = key.private_bytes(
        serialization.Encoding.PEM,
        serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    ).decode()
    path = tmp_path / "key.json"
    path.write_text(
        json.dumps(
            {
                "type": "service_account",
                "project_id": "skincare-from-file",
                "private_key_id": "test",
                "private_key": pem,
                "client_email": "push@skincare-from-file.iam.gserviceaccount.com",
                "token_uri": "https://oauth2.googleapis.com/token",
            }
        )
    )

    fcm = FcmSender.from_file(str(path))

    assert fcm._url == "https://fcm.googleapis.com/v1/projects/skincare-from-file/messages:send"
    assert fcm._credentials._scopes == ["https://www.googleapis.com/auth/firebase.messaging"]


# ---------- Settings ----------


def test_fcm_needs_the_key_file():
    with pytest.raises(ValidationError, match="PUSH_BACKEND=fcm needs FCM_CREDENTIALS_FILE"):
        Settings(push_backend="fcm", fcm_credentials_file="")


def test_a_missing_key_file_only_skips_the_push(monkeypatch, caplog):
    from app.core.config import get_settings

    monkeypatch.setattr(get_settings(), "push_backend", "fcm")

    def broken():
        raise FileNotFoundError("no key")

    monkeypatch.setattr(push_service, "get_sender", broken)
    with caplog.at_level(logging.ERROR, logger="app.push"):
        result = push_service.send([PHONE_1], REMINDER)

    assert result.sent == 0
    assert "Push is not set up" in caplog.text


# ---------- Sending saved notifications (scheduler: push_all) ----------


def add_phones(db: Session, user: User, *tokens: str) -> None:
    db.add_all(UserDevice(user_id=user.id, fcm_token=t, platform="android") for t in tokens)
    db.flush()


def saved(db: Session, user: User) -> Notification:
    return notification_service.notify(db, user_id=user.id, type="reminder", message="Evening routine")


def tokens_of(db: Session, user: User) -> set[str]:
    return {d.fcm_token for d in db.query(UserDevice).filter_by(user_id=user.id)}


def test_every_phone_gets_the_saved_notification(db, app_user, fake_fcm: FakeFcm):
    add_phones(db, app_user, PHONE_1, PHONE_2)
    notification = saved(db, app_user)

    assert notification_service.push_all(db, [notification]) == 2
    assert {token for token, _ in fake_fcm.sent} == {PHONE_1, PHONE_2}
    push = fake_fcm.sent[0][1]
    assert push.data == {"notification_id": str(notification.id), "type": "reminder"}
    assert push.body == "Evening routine"


def test_an_appointment_reminder_carries_its_appointment(db, app_user, fake_fcm: FakeFcm):
    add_phones(db, app_user, PHONE_1)
    notification = notification_service.notify(
        db,
        user_id=app_user.id,
        type="appointment_update",
        message="At Test Hospital, today at 4:00 PM.",
        details={"appointment_id": 42},
    )

    notification_service.push_all(db, [notification])

    [(_, push)] = fake_fcm.sent
    assert push.data == {
        "notification_id": str(notification.id),
        "type": "appointment_update",
        "appointment_id": "42",  # FCM data values are strings
    }


def test_a_gone_phone_is_deleted_and_the_others_kept(db, app_user, fake_fcm: FakeFcm):
    add_phones(db, app_user, PHONE_1, PHONE_2)
    fake_fcm.dead.add(PHONE_1)

    assert notification_service.push_all(db, [saved(db, app_user)]) == 1
    assert tokens_of(db, app_user) == {PHONE_2}


def test_a_failed_push_keeps_the_phone_and_the_inbox(db, app_user, fake_fcm: FakeFcm):
    add_phones(db, app_user, PHONE_1)
    fake_fcm.failing.add(PHONE_1)
    notification = saved(db, app_user)

    assert notification_service.push_all(db, [notification]) == 0
    assert tokens_of(db, app_user) == {PHONE_1}  # Google was only busy
    assert db.get(Notification, notification.id) is not None


# ---------- Inside a request: after the answer (push_after_response) ----------


def test_inside_a_request_the_push_waits_for_the_answer(db, app_user, fake_fcm: FakeFcm):
    add_phones(db, app_user, PHONE_1, PHONE_2)
    fake_fcm.dead.add(PHONE_2)
    background = BackgroundTasks()

    notification_service.push_after_response(background, db, [saved(db, app_user)])
    assert fake_fcm.sent == []  # nothing yet: the phone is still waiting for its answer

    asyncio.run(background())  # what FastAPI runs once the answer has gone
    assert [token for token, _ in fake_fcm.sent] == [PHONE_1]
    assert tokens_of(db, app_user) == {PHONE_1}  # deleted in its own session


def test_no_phone_no_background_work(db, app_user, fake_fcm: FakeFcm):
    background = BackgroundTasks()
    notification_service.push_after_response(background, db, [saved(db, app_user)])
    assert background.tasks == []
