"""Weather tips on the admin website (page 13)."""

import pytest
from sqlalchemy import func, select, text

from app.controllers import admin_tips_controller
from app.db.session import SessionLocal
from app.models import AuditLog, SkinConcern, WeatherSkinTip
from app.repositories import weather_tip_repository
from tests.admin.conftest import headers

URL = "/admin/weather-tips"
NEW = {"weather_condition": "hot", "tip_text": "Keep your sunscreen in the shade", "priority": 3}


@pytest.fixture
def as_mod(client, moderator):
    return lambda method, path, **kw: client.request(method, path, headers=headers(moderator), **kw)


@pytest.fixture
def general(db) -> WeatherSkinTip:
    """The only tip for any skin type on humid days."""
    tip = WeatherSkinTip
    return db.scalars(
        select(tip).where(tip.weather_condition == "humid", tip.skin_type.is_(None))
    ).one()


def refused(answer) -> tuple[int, str]:
    return answer.status_code, answer.json()["error"]["code"]


def path(tip: WeatherSkinTip) -> str:
    return f"{URL}/{tip.id}"


def test_the_list_shows_every_tip_the_first_chosen_first(as_mod, db, general):
    db.get(WeatherSkinTip, 15).is_active = False
    db.commit()
    tips = as_mod("GET", URL).json()
    assert len(tips) == 18
    weathers = [t["weather_condition"] for t in tips]
    assert weathers == sorted(weathers)
    assert [t["is_active"] for t in tips if t["id"] == 15] == [False]
    for weather in set(weathers):
        own = [t for t in tips if t["weather_condition"] == weather]
        assert own == sorted(
            own, key=lambda t: (t["skin_type"] is None, t["skin_type"] or "", -t["priority"])
        )
    concern = next(t["concern"] for t in tips if t["concern"])
    assert db.get(SkinConcern, concern["id"]).display_name == concern["name"]


def test_a_tip_is_added(as_mod, client, db, moderator):
    redness = db.scalar(select(SkinConcern).where(SkinConcern.name == "redness"))
    body = NEW | {"skin_type": "dry", "concern_id": redness.id}
    answer = as_mod("POST", URL, json=body)
    assert answer.status_code == 201
    tip = answer.json()
    assert tip == {
        "id": tip["id"], "weather_condition": "hot", "skin_type": "dry",
        "concern": {"id": redness.id, "name": redness.display_name},
        "tip_text": "Keep your sunscreen in the shade.", "priority": 3, "is_active": True,
    }  # fmt: skip
    assert tip["id"] in [t["id"] for t in client.get("/weather-tips").json()]
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id, entry.target_id) == (
        "tip.created", moderator.id, tip["id"],
    )  # fmt: skip
    assert entry.details["after"]["concern"] == redness.display_name


@pytest.mark.parametrize(
    "change",
    [
        {"tip_text": " "}, {"tip_text": "x" * 301}, {"priority": 0}, {"priority": 11},
        {"weather_condition": "snowy"}, {"skin_type": "sensitive skin"}, {"surprise": 1},
    ],
)  # fmt: skip
def test_what_a_tip_cannot_be(as_mod, general, change):
    assert refused(as_mod("POST", URL, json=NEW | change)) == (422, "validation_error")
    assert refused(as_mod("PATCH", path(general), json=change)) == (422, "validation_error")


@pytest.mark.parametrize("field", ["tip_text", "priority", "weather_condition", "is_active"])
def test_a_field_cannot_be_emptied(as_mod, general, field):
    assert refused(as_mod("PATCH", path(general), json={field: None}))[0] == 422


@pytest.mark.parametrize("word", ["cures", "Medicine", "diagnosis", "healthy skin", "adapalene"])
def test_words_the_app_never_says(as_mod, db, general, word):
    body = {"tip_text": f"This {word} for you"}
    for answer in (as_mod("POST", URL, json=NEW | body), as_mod("PATCH", path(general), json=body)):
        assert refused(answer) == (422, "wording_not_allowed")
        assert answer.json()["error"]["details"] == {"words": word}
    assert db.scalar(select(func.count(AuditLog.id))) == 0


def test_the_texts_the_app_already_has_are_all_allowed(as_mod, db):
    for tip in weather_tip_repository.list_all(db):
        admin_tips_controller.wording_service.check(tip.tip_text)


def test_a_concern_that_does_not_exist(as_mod, general):
    body = {"concern_id": 999_999}
    assert refused(as_mod("POST", URL, json=NEW | body)) == (422, "unknown_concern")
    assert refused(as_mod("PATCH", path(general), json=body)) == (422, "unknown_concern")


def test_the_same_tip_twice(as_mod, db):
    assert as_mod("POST", URL, json=NEW).status_code == 201
    again = NEW | {"tip_text": "KEEP your sunscreen in the shade."}
    assert refused(as_mod("POST", URL, json=again)) == (409, "tip_exists")
    other = as_mod("POST", URL, json=again | {"skin_type": "oily"})
    assert other.status_code == 201  # for another skin type it is another tip
    answer = as_mod("PATCH", f"{URL}/{other.json()['id']}", json={"skin_type": None})
    assert refused(answer) == (409, "tip_exists")
    db.expire_all()
    assert db.get(WeatherSkinTip, other.json()["id"]).skin_type == "oily"


@pytest.mark.parametrize(
    "change", [{"is_active": False}, {"skin_type": "oily"}, {"weather_condition": "hot"}]
)
def test_every_weather_keeps_a_tip_for_everyone(as_mod, db, general, change):
    assert refused(as_mod("PATCH", path(general), json=change)) == (409, "last_general_tip")
    db.expire_all()
    assert (general.is_active, general.skin_type, general.weather_condition) == (
        True, None, "humid",
    )  # fmt: skip
    assert db.scalar(select(func.count(AuditLog.id))) == 0

    for extra in ({"is_active": False}, {"skin_type": "dry"}):  # neither helps
        text_ = {"tip_text": f"Drink some water {extra}"}
        assert as_mod("POST", URL, json=NEW | {"weather_condition": "humid"} | extra | text_)
        assert refused(as_mod("PATCH", path(general), json=change)) == (409, "last_general_tip")

    assert as_mod("POST", URL, json=NEW | {"weather_condition": "humid"}).status_code == 201
    assert as_mod("PATCH", path(general), json=change).status_code == 200


def test_a_tip_is_changed_and_the_change_is_recorded(as_mod, client, db, general):
    old, acne = general.tip_text, general.related_skin_concern.display_name
    redness = db.scalar(select(SkinConcern).where(SkinConcern.name == "redness"))
    body = {"tip_text": "Rinse your face at noon", "priority": general.priority,
            "concern_id": redness.id}  # fmt: skip
    answer = as_mod("PATCH", path(general), json=body)
    assert answer.json()["tip_text"] == "Rinse your face at noon."
    entry = db.scalar(select(AuditLog))
    assert entry.action == "tip.updated"
    assert entry.details["before"] == {"tip_text": old, "concern": acne}
    assert entry.details["after"] == {
        "tip_text": "Rinse your face at noon.", "concern": redness.display_name,
    }  # fmt: skip

    assert as_mod("PATCH", path(general), json={"concern_id": None}).json()["concern"] is None
    assert db.scalar(select(func.count(AuditLog.id))) == 2


def test_nothing_changed_nothing_recorded(as_mod, db, general):
    assert as_mod("PATCH", path(general), json={"priority": general.priority}).status_code == 200
    assert db.scalar(select(func.count(AuditLog.id))) == 0


def test_a_tip_that_does_not_exist(as_mod):
    assert refused(as_mod("PATCH", f"{URL}/999999", json={"priority": 2})) == (404, "tip_not_found")


def test_two_admins_cannot_change_tips_at_once(as_mod, general, monkeypatch):
    """Each would see the other's tip as the one that stays."""
    waits = []
    record = admin_tips_controller.audit_service.record

    def look(*args, **kwargs):
        with SessionLocal() as other:
            other.execute(text("SET lock_timeout = '100ms'"))
            try:
                # what changing a row asks for
                other.execute(text("LOCK TABLE weather_skin_tips IN ROW EXCLUSIVE MODE"))
                waits.append(False)
            except Exception:
                waits.append(True)
            other.rollback()
            other.execute(text("SET lock_timeout = '100ms'"))
            assert len(weather_tip_repository.list_active(other)) == 18  # the forecast reads on
        record(*args, **kwargs)

    monkeypatch.setattr(admin_tips_controller.audit_service, "record", look)
    assert as_mod("PATCH", path(general), json={"priority": 9}).status_code == 200
    assert waits == [True]


def test_who_may_open_it(client, user_headers, general):
    for method, url in (("GET", URL), ("POST", URL), ("PATCH", path(general))):
        body = {} if method == "GET" else {"json": NEW}
        assert client.request(method, url, **body).status_code == 401
        assert client.request(method, url, headers=user_headers, **body).status_code == 401


def test_never_kept_by_a_browser(as_mod):
    assert as_mod("GET", URL).headers["Cache-Control"] == "no-store"
