"""Badges on the admin website (page 14)."""

import io

import pytest
from PIL import Image
from sqlalchemy import func, select, text

from app.controllers import admin_badges_controller
from app.db.session import SessionLocal
from app.models import Achievement, AuditLog, User, UserAchievement
from app.services import achievement_service, image_storage_service
from app.services.image_storage_service import ImageStorageError
from tests.admin.conftest import headers

URL = "/admin/badges"
NEW = {
    "title": "14-Day Streak", "description": "Complete your routine 14 days in a row",
    "criteria_type": "streak_days", "criteria_value": 14,
}  # fmt: skip


@pytest.fixture
def as_mod(client, moderator):
    return lambda method, path, **kw: client.request(method, path, headers=headers(moderator), **kw)


@pytest.fixture
def three(db) -> Achievement:
    return db.scalars(select(Achievement).where(Achievement.title == "3-Day Streak")).one()


@pytest.fixture
def cloud(monkeypatch) -> list[tuple[bytes, str]]:
    stored = []

    def upload(settings, file, public_id):
        stored.append((file, public_id))
        return f"https://res.cloudinary.com/x/{public_id}.png"

    monkeypatch.setattr(image_storage_service, "upload", upload)
    return stored


def picture() -> bytes:
    out = io.BytesIO()
    Image.new("RGBA", (1000, 1000), (255, 0, 0, 0)).save(out, "PNG")
    return out.getvalue()


def give(db, badge: Achievement, count: int) -> None:
    for n in range(count):
        user = User(full_name=f"User {n}", email=f"u{n}@example.com", password_hash="x")
        db.add(user)
        db.flush()
        db.add(UserAchievement(user_id=user.id, achievement_id=badge.id))
    db.commit()


def refused(answer) -> tuple[int, str]:
    return answer.status_code, answer.json()["error"]["code"]


def path(badge: Achievement) -> str:
    return f"{URL}/{badge.id}"


def shown(as_mod, badge: Achievement) -> dict:
    return next(b for b in as_mod("GET", URL).json() if b["id"] == badge.id)


@pytest.mark.parametrize(
    ("count", "users", "locked"), [(0, 0, False), (1, None, True), (4, None, True), (5, 5, True)]
)
def test_a_small_number_of_users_is_never_said(as_mod, db, three, count, users, locked):
    give(db, three, count)
    badge = shown(as_mod, three)
    assert (badge["users"], badge["goal_locked"]) == (users, locked)


def test_the_list_shows_switched_off_badges_too(as_mod, client, db, three):
    three.is_active = False
    db.commit()
    assert len(as_mod("GET", URL).json()) == 6
    assert shown(as_mod, three)["is_active"] is False
    assert len(client.get("/achievements").json()) == 5


def test_a_badge_is_added(as_mod, client, db, moderator):
    answer = as_mod("POST", URL, json=NEW)
    assert answer.status_code == 201
    badge = answer.json()
    assert badge == NEW | {
        "id": badge["id"], "description": "Complete your routine 14 days in a row.",
        "icon_url": None, "is_active": True, "users": 0, "goal_locked": False,
    }  # fmt: skip
    assert "14-Day Streak" in [b["title"] for b in client.get("/achievements").json()]
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id, entry.target_id, entry.details["label"]) == (
        "badge.created", moderator.id, badge["id"], "14-Day Streak",
    )  # fmt: skip


@pytest.mark.parametrize(
    "change",
    [
        {"title": " "}, {"title": "x" * 41}, {"description": " "}, {"description": "x" * 151},
        {"criteria_value": 0}, {"criteria_value": 1001}, {"criteria_type": "logins"},
        {"icon_url": "https://example.com/x.png"},
    ],
)  # fmt: skip
def test_what_a_badge_cannot_be(as_mod, three, change):
    assert refused(as_mod("POST", URL, json=NEW | change)) == (422, "validation_error")
    assert refused(as_mod("PATCH", path(three), json=change)) == (422, "validation_error")


@pytest.mark.parametrize("field", ["title", "description", "criteria_value", "is_active"])
def test_a_field_cannot_be_emptied(as_mod, three, field):
    assert refused(as_mod("PATCH", path(three), json={field: None}))[0] == 422


@pytest.mark.parametrize("field", ["title", "description"])
def test_words_the_app_never_says(as_mod, three, field):
    body = {field: "Healthy skin"}
    assert refused(as_mod("POST", URL, json=NEW | body)) == (422, "wording_not_allowed")
    assert refused(as_mod("PATCH", path(three), json=body)) == (422, "wording_not_allowed")


def test_a_title_is_used_once(as_mod, db, three):
    for title in ("7-day STREAK", "7-Day Streak"):
        other = {"title": title}
        assert refused(as_mod("POST", URL, json=NEW | other)) == (409, "badge_exists")
        assert refused(as_mod("PATCH", path(three), json=other)) == (409, "badge_exists")
    assert as_mod("PATCH", path(three), json={"title": "3-day streak"}).status_code == 200
    db.expire_all()
    assert three.title == "3-day streak"  # its own title, in other capitals


def test_the_goal_of_a_switched_off_badge_is_free(as_mod, three):
    assert as_mod("PATCH", path(three), json={"is_active": False}).status_code == 200
    assert as_mod("POST", URL, json=NEW | {"criteria_value": 3}).status_code == 201


def test_two_active_badges_never_have_the_same_goal(as_mod, three):
    same = {"criteria_value": 7}
    assert refused(as_mod("POST", URL, json=NEW | same)) == (409, "badge_goal_exists")
    assert refused(as_mod("PATCH", path(three), json=same)) == (409, "badge_goal_exists")
    off = as_mod("POST", URL, json=NEW | same | {"is_active": False})
    assert off.status_code == 201
    answer = as_mod("PATCH", f"{URL}/{off.json()['id']}", json={"is_active": True})
    assert refused(answer) == (409, "badge_goal_exists")
    scans = NEW | {"title": "Seven Scans", "criteria_type": "scans_completed", "criteria_value": 7}
    assert as_mod("POST", URL, json=scans).status_code == 201


@pytest.mark.parametrize(
    "change", [{"criteria_value": 5}, {"criteria_type": "scans_completed"}], ids=["goal", "kind"]
)
def test_the_goal_is_locked_once_somebody_has_it(as_mod, db, three, change):
    assert as_mod("PATCH", path(three), json=change).status_code == 200
    db.refresh(three)
    three.criteria_type, three.criteria_value = "streak_days", 3
    give(db, three, 1)
    answer = as_mod("PATCH", path(three), json=change | {"title": "Changed"})
    assert refused(answer) == (409, "badge_goal_locked")
    db.expire_all()
    assert (three.title, three.criteria_type, three.criteria_value) == (
        "3-Day Streak", "streak_days", 3,
    )  # fmt: skip
    # the words can still be corrected, with the goal sent back as it is
    body = {"title": "Three days", "criteria_type": "streak_days", "criteria_value": 3}
    assert as_mod("PATCH", path(three), json=body).status_code == 200


def test_the_change_is_recorded(as_mod, db, three):
    as_mod("PATCH", path(three), json={"title": "Three days", "criteria_value": 3})
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.details["label"]) == ("badge.updated", "3-Day Streak")
    assert entry.details["before"] == {"title": "3-Day Streak"}
    assert entry.details["after"] == {"title": "Three days"}
    as_mod("PATCH", path(three), json={"title": "Three days"})
    assert db.scalar(select(func.count(AuditLog.id))) == 1


def test_a_switched_off_badge_stays_with_who_earned_it(
    as_mod, client, db, three, app_user, user_headers
):
    seven = db.scalars(select(Achievement).where(Achievement.title == "7-Day Streak")).one()
    db.add(UserAchievement(user_id=app_user.id, achievement_id=three.id))
    db.commit()
    for badge in (three, seven):
        assert as_mod("PATCH", path(badge), json={"is_active": False}).status_code == 200
    mine = {
        b["title"]: b["earned"]
        for b in client.get("/me/achievements", headers=user_headers).json()
    }
    assert mine["3-Day Streak"] is True and "7-Day Streak" not in mine
    give(db, seven, 1)  # another user's badge is not shown to me
    titles = [b["title"] for b in client.get("/me/achievements", headers=user_headers).json()]
    assert "7-Day Streak" not in titles


def test_a_badge_being_given_waits_for_the_goal(as_mod, db, three, monkeypatch):
    waits = []
    record = admin_badges_controller.audit_service.record

    def look(*args, **kwargs):
        with SessionLocal() as other:
            other.execute(text("SET lock_timeout = '100ms'"))
            for question in (  # what giving a badge asks for (its foreign key), and another admin
                "SELECT 1 FROM achievements WHERE id = :id FOR KEY SHARE",
                "LOCK TABLE achievements IN ROW EXCLUSIVE MODE",
            ):
                try:
                    other.execute(text(question), {"id": three.id} if ":id" in question else {})
                    waits.append(False)
                except Exception:
                    waits.append(True)
                other.rollback()
                other.execute(text("SET lock_timeout = '100ms'"))
        record(*args, **kwargs)

    monkeypatch.setattr(admin_badges_controller.audit_service, "record", look)
    assert as_mod("PATCH", path(three), json={"criteria_value": 4}).status_code == 200
    assert waits == [True, True]


# ---------- The picture ----------


@pytest.fixture
def send(client, moderator, three):
    return lambda file, badge_id=None: client.put(
        f"{URL}/{badge_id or three.id}/picture", content=file, headers=headers(moderator)
    )


def test_a_picture_is_stored_and_shown(client, db, send, cloud, three):
    answer = send(picture())
    assert answer.status_code == 200
    ((file, name),) = cloud
    assert name.startswith("skincare/badges/admin-")
    stored = Image.open(io.BytesIO(file))
    assert (stored.format, stored.size, stored.getpixel((0, 0))[3]) == ("PNG", (400, 400), 0)
    url = f"https://res.cloudinary.com/x/{name}.png"
    assert answer.json()["icon_url"] == url
    assert url in [b["icon_url"] for b in client.get("/achievements").json()]
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.target_id) == ("badge.picture_changed", three.id)
    assert (entry.details["before"], entry.details["after"]) == (
        {"icon_url": None}, {"icon_url": url},
    )  # fmt: skip


def test_the_picture_is_taken_away(as_mod, db, send, cloud, three):
    send(picture())
    assert as_mod("DELETE", f"{path(three)}/picture").json()["icon_url"] is None
    assert as_mod("DELETE", f"{path(three)}/picture").status_code == 200  # nothing left to do
    assert db.scalar(select(func.count(AuditLog.id))) == 2


def test_a_picture_that_is_refused_or_not_stored(db, send, cloud, three, monkeypatch):
    assert refused(send(b"<svg/>")) == (422, "picture_refused")
    assert refused(send(picture(), 999_999)) == (404, "badge_not_found")
    assert cloud == []

    def down(*args):
        raise ImageStorageError("secret details")

    monkeypatch.setattr(image_storage_service, "upload", down)
    assert refused(send(picture())) == (503, "picture_unavailable")
    db.expire_all()
    assert three.icon_url is None and db.scalar(select(func.count(AuditLog.id))) == 0


def test_a_new_badge_comes_with_its_picture(db, three):
    """In the answer of the tick that earned it (the app's "New badge" window)."""
    from app.schemas.reference import NewAchievementOut

    three.icon_url = "https://res.cloudinary.com/x/three.png"
    out = NewAchievementOut(
        **{f: getattr(three, f) for f in ("id", "title", "description", "icon_url",
                                          "criteria_type", "criteria_value")},
        earned_text=achievement_service.earned_text(three),
    )  # fmt: skip
    assert out.icon_url == three.icon_url


def test_who_and_which(client, as_mod, user_headers, three):
    for method, url in (
        ("GET", URL), ("POST", URL), ("PATCH", path(three)),
        ("PUT", f"{path(three)}/picture"), ("DELETE", f"{path(three)}/picture"),
    ):  # fmt: skip
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401
    for method, end in (("PATCH", ""), ("DELETE", "/picture")):
        body = {"json": {"title": "X"}} if method == "PATCH" else {}
        assert refused(as_mod(method, f"{URL}/999999{end}", **body)) == (404, "badge_not_found")


def test_never_kept_by_a_browser(as_mod):
    assert as_mod("GET", URL).headers["Cache-Control"] == "no-store"
