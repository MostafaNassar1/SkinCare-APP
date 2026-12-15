"""The parts of the backend working together (Phase 3 Step 6.1), through the API only."""

from pydantic import SecretStr
from sqlalchemy import Connection, text

from app.core.config import get_settings
from app.services import maintenance_service, scheduler_service
from app.services.weekdays import WEEKDAYS
from tests.auth.conftest import PASSWORD, login, sign_up
from tests.journeys.conftest import face, new_session, today_at

BASE = {"cleanse", "moisturize", "protect"}
ALL_WEEK = list(WEEKDAYS)


def rows_of(connection: Connection, user_id: int) -> dict[str, int]:
    """table -> rows still belonging to this user, in every table with a user_id."""
    tables = connection.scalars(
        text(
            "SELECT table_name FROM information_schema.columns "
            "WHERE table_schema = 'public' AND column_name = 'user_id'"
        )
    ).all()
    counts = {
        t: connection.scalar(text(f'SELECT count(*) FROM "{t}" WHERE user_id = :u'), {"u": user_id})
        for t in tables
    }
    return {table: count for table, count in counts.items() if count}


# ---------- the normal life of an account ----------


def test_from_sign_up_to_a_seven_day_streak_to_a_deleted_account(
    phone, connection, join, ai, storage, night, outbox
):
    # sign up: no login before the emailed code
    assert sign_up(phone).status_code == 201
    assert login(phone).json()["error"]["code"] == "email_not_verified"
    assert sign_up(phone).json()["error"]["code"] == "code_recently_sent"
    night()
    aya = join()  # the next day, signing up again replaces the unverified account

    # quiz and first scan
    assert aya.quiz(after_washing="all_shiny", midday_shine="everywhere")["skin_type"] == "oily"
    ai.result = face(spots=18, pustules=2)  # 20 spots = moderate
    scan = aya.scan()
    assert {c["name"]: c["severity"] for c in scan["concerns"]} == {
        "acne": "moderate", "pustules": "moderate",
    }  # fmt: skip
    assert [a["title"] for a in scan["new_achievements"]] == ["First Scan"]
    assert scan["detected_spots"]["count"] == 20 and not scan["referral_needs_choice"]
    assert len(storage.photos) == 1

    # one routine for the photo's concerns and the quiz's
    advice = aya.get("/me/recommendations")
    assert {c["name"] for c in advice["concerns"]} == {"acne", "pustules", "oiliness"}
    assert aya.error("GET", "/me/routine", 404) == "no_routine"
    day = aya.save(aya.top_picks())
    assert len(day["morning"] + day["evening"]) == len(advice["steps"])
    assert day["done_count"] == 0 and not day["complete"]

    # 08:05: the reminder lists what is still to do; a second run sends nothing more
    with new_session(connection) as db:
        assert scheduler_service.run_due(db, today_at(8, 5)).routine_reminders == 1
    with new_session(connection) as db:
        assert scheduler_service.run_due(db, today_at(8, 10)).routine_reminders == 0
    inbox = aya.get("/me/notifications")["notifications"]
    assert {n["type"] for n in inbox} == {"reminder", "achievement"}

    # the morning is done: the evening reminder names only the evening
    badges = []
    for step in aya.get("/me/routine")["morning"]:
        badges += [a["title"] for a in aya.tick(step)["new_achievements"]]
    assert aya.streak() == 0
    with new_session(connection) as db:
        assert scheduler_service.run_due(db, today_at(21, 5)).routine_reminders == 1
    evening = aya.get("/me/notifications")["notifications"][0]["message"]
    assert "Acne Treatment" in evening and "Sunscreen" not in evening

    # seven whole days
    badges += aya.tick_all()
    for _ in range(6):
        night()
        assert aya.get("/me/routine")["done_count"] == 0  # a new day starts empty
        badges += aya.tick_all()
    assert aya.streak() == 7
    assert sorted(badges) == ["3-Day Streak", "7-Day Streak", "Consistent Care"]
    history = aya.get("/me/routine/history")["days"]
    assert len(history) == 7 and all(d["complete"] for d in history)
    earned = {a["title"] for a in aya.get("/me/achievements") if a["earned"]}
    assert earned == {"First Scan", *badges}

    # the photo of a kept scan is never cleaned up
    with new_session(connection) as db:
        assert maintenance_service.delete_scan_photos(db) == 0
    assert len(storage.photos) == 1

    # a second scan: the newest one decides the advice, both are in the progress
    ai.result = face(spots=4)
    aya.scan()
    assert [p["spots"] for p in aya.get("/me/scans/progress")["points"]] == [20, 4]
    assert {c["name"]: c["severity"] for c in aya.get("/me/recommendations")["concerns"]} == {
        "acne": "mild", "oiliness": "mild",
    }  # fmt: skip

    # delete the account: nothing is left, photos included
    user_id = aya.get("/me/profile")["id"]
    assert {"routines", "scan_results", "notifications"} <= rows_of(connection, user_id).keys()
    wrong = aya.error("DELETE", "/me", 403, json={"password": "wrong-password"})
    assert wrong == "reauthentication_failed"
    aya.call("DELETE", "/me", 204, json={"password": PASSWORD})
    assert rows_of(connection, user_id) == {}
    assert aya.error("GET", "/me/profile", 401) == "unauthorized"
    assert login(phone).json()["error"]["code"] == "invalid_credentials"
    assert len(storage.photos) == 2
    with new_session(connection) as db:
        assert maintenance_service.delete_scan_photos(db) == 2
    assert storage.photos == {}
    assert outbox[-1].to == aya.email and "deleted" in outbox[-1].subject.lower()

    # the same email can start again, from nothing
    again = join()
    assert again.get("/me/scans")["scans"] == []
    assert again.error("GET", "/me/routine", 404) == "no_routine"


# ---------- the dermatologist referral ----------


def test_acne_that_became_severe_pauses_the_treatment_until_the_user_decides(
    join, ai, storage, night
):
    aya = join()
    aya.quiz()
    ai.result = face(spots=18, pustules=2)
    aya.scan()
    aya.save(aya.top_picks())
    aya.tick_all()
    night()

    ai.result = face(spots=80)
    scan = aya.scan()
    assert scan["see_dermatologist"] and scan["referral_needs_choice"]
    referral = aya.get("/me/referral")
    assert [r["code"] for r in referral["reasons"]] == ["acne"] and referral["needs_choice"]
    paused = {s["title"] for s in referral["paused_steps"]}
    assert paused == {"Acne Treatment", "Spot Treatment"}
    assert aya.refused_tick(aya.step("Acne Treatment")) == "step_paused"
    # the new advice: gentle steps only, and see a dermatologist
    advice = aya.get("/me/recommendations")
    assert advice["see_dermatologist"] == ["acne"]
    assert {s["step_category"] for s in advice["steps"]} == BASE

    # the streak goes on with the gentle steps
    aya.tick_all()
    assert aya.streak() == 2

    # the user asked a dermatologist and continues
    answer = aya.call("PUT", "/me/referral", json={"choice": "continue"})
    assert answer["paused_steps"] == [] and not answer["needs_choice"]
    aya.tick(aya.step("Acne Treatment"))

    # the same reason in another scan does not ask again
    night()
    assert aya.scan()["referral_needs_choice"] is False
    assert not aya.step("Acne Treatment")["paused"]


def test_a_changing_spot_is_never_treated_as_a_dark_spot(join):
    aya = join()
    aya.quiz(dark_patches="clear")
    aya.save(aya.top_picks())
    dark = {s["title"] for s in aya.today() if s["step_category"] == "treat"}
    assert dark == {"Brightening Serum", "Spot Fading Treatment"}

    aya.quiz(dark_patches="clear", changing_spot="yes")

    assert aya.get("/me/recommendations")["changing_spot_warning"]
    assert {s["title"] for s in aya.get("/me/referral")["paused_steps"]} == dark
    aya.tick_all()  # the rest of the routine can be completed

    # saving the new advice removes those steps and the pause with them
    aya.save(aya.top_picks())
    assert {s["step_category"] for s in aya.today()} == BASE
    assert aya.get("/me/referral")["paused_steps"] == []


def test_deleting_the_severe_scan_does_not_restart_the_treatment_by_itself(join, ai, storage):
    aya = join()
    ai.result = face(spots=20)
    aya.scan()
    aya.save(aya.top_picks())
    ai.result = face(spots=80)
    severe = aya.scan()

    aya.call("DELETE", f"/me/scans/{severe['id']}", 204)

    assert aya.get("/me/recommendations")["see_dermatologist"] == []
    assert aya.step("Acne Treatment")["paused"]
    aya.call("PUT", "/me/referral", json={"choice": "continue"})
    assert not aya.step("Acne Treatment")["paused"]


# ---------- safety: pregnancy and allergies ----------


def test_a_pregnancy_declared_later_stops_the_retinol(join, ai, storage, night):
    aya = join()
    aya.quiz()
    ai.result = face(wrinkles="mild")
    aya.scan()
    with_retinol = aya.top_picks(days_of={"Anti-Aging Treatment": ALL_WEEK})
    aya.save(with_retinol)
    aya.tick_all()
    night()

    aya.call("PATCH", "/me/profile", json={"is_pregnant_or_breastfeeding": True})

    paused = aya.get("/me/routine/paused")["steps"]
    assert [s["title"] for s in paused] == ["Anti-Aging Treatment"]
    assert paused[0]["problems"][0]["reason"] == "pregnancy"
    assert aya.refused_tick(aya.step("Anti-Aging Treatment")) == "step_paused"
    # there is no way to continue, and a phone with an old screen cannot save the retinol again
    assert aya.error("PUT", "/me/referral", 409, json={"choice": "continue"}) == "no_referral"
    old_screen = aya.error("PUT", "/me/routine", 422, json={"steps": with_retinol})
    assert old_screen == "unknown_step"
    assert aya.step("Anti-Aging Treatment")["paused"]  # the refused save changed nothing

    # the safe routine: the peptide serum covers the wrinkles
    advice = aya.get("/me/recommendations")
    assert [(s["title"], s["reason"]) for s in advice["skipped"]] == [
        ("Anti-Aging Treatment", "pregnancy")
    ]
    aya.save(aya.top_picks())
    titles = {s["title"] for s in aya.today()}
    assert "Firming Serum" in titles and "Anti-Aging Treatment" not in titles
    assert aya.get("/me/routine/paused")["steps"] == []
    aya.tick_all()
    assert aya.streak() == 2
    # yesterday is still shown as it was, retinol done
    yesterday = aya.get("/me/routine/history")["days"][0]
    day = aya.get(f"/me/routine?date={yesterday['date']}")
    old = next(s for s in day["evening"] if s["title"] == "Anti-Aging Treatment")
    assert old["done"] and day["complete"] and not day["can_log"]


def test_an_allergy_ticked_by_mistake_brings_the_step_back(join, ai, storage):
    aya = join()
    ai.result = face(spots=20)
    aya.scan()
    aya.save(aya.top_picks())  # Effaclar Duo+M contains fragrance
    fragrance = aya.ingredient("Fragrance (Parfum)")

    aya.call("PUT", "/me/allergies", json={"ingredient_ids": [fragrance]})
    assert aya.step("Acne Treatment")["pause_reason"] == "safety"
    aya.call("PUT", "/me/allergies", json={"ingredient_ids": []})

    assert not aya.step("Acne Treatment")["paused"]
    aya.tick_all()


def test_continuing_after_a_referral_never_unlocks_an_unsafe_product(join, ai, storage):
    aya = join()
    ai.result = face(spots=20)
    aya.scan()
    aya.save(aya.top_picks())
    fragrance = aya.ingredient("Fragrance (Parfum)")
    aya.call("PUT", "/me/allergies", json={"ingredient_ids": [fragrance]})
    ai.result = face(spots=80)
    aya.scan()

    aya.call("PUT", "/me/referral", json={"choice": "continue"})

    step = aya.step("Acne Treatment")
    assert step["paused"] and step["pause_reason"] == "safety"
    assert aya.refused_tick(step) == "step_paused"


# ---------- when something goes wrong ----------


def test_a_refused_photo_leaves_nothing_and_the_next_one_works(join, ai, storage, connection):
    aya = join()
    aya.agree_to_scans()
    ai.refuse = ("photo_blurry", "photo_too_dark")
    assert aya.error("POST", "/me/scans", 422, content=b"photo") == "photo_refused"
    assert aya.get("/me/scans")["scans"] == [] and storage.photos == {}
    assert connection.scalar(text("SELECT count(*) FROM scan_photo_deletions")) == 0

    ai.refuse = ()
    ai.result = face(spots=5)
    assert aya.scan()["new_achievements"]  # still the first scan
    assert len(aya.get("/me/scans")["scans"]) == 1


def test_a_storage_failure_saves_nothing_and_the_old_advice_stays(join, ai, storage):
    aya = join()
    ai.result = face(spots=5)
    aya.scan()
    storage.fail = True
    ai.result = face(spots=80)

    assert aya.error("POST", "/me/scans", 503, content=b"photo") == "scan_unavailable"

    storage.fail = False
    assert len(aya.get("/me/scans")["scans"]) == 1
    assert aya.get("/me/recommendations")["see_dermatologist"] == []
    assert aya.get("/me/referral")["reasons"] == []


def test_a_photo_that_cannot_be_deleted_yet_is_deleted_later(join, ai, storage, connection, night):
    aya = join()
    scan = aya.scan()
    aya.call("DELETE", f"/me/scans/{scan['id']}", 204)
    storage.fail = True
    with new_session(connection) as db:
        assert maintenance_service.delete_scan_photos(db) == 0
    assert len(storage.photos) == 1

    storage.fail = False
    night()
    with new_session(connection) as db:
        assert maintenance_service.delete_scan_photos(db) == 1
    assert storage.photos == {}


def test_the_external_trigger_removes_photos_too(phone, join, ai, storage, monkeypatch):
    monkeypatch.setattr(get_settings(), "scheduler_secret", SecretStr("secret-key"))
    aya = join()
    scan = aya.scan()
    aya.call("DELETE", f"/me/scans/{scan['id']}", 204)

    answer = phone.post("/internal/scheduler/run", headers={"X-Scheduler-Key": "secret-key"})

    assert answer.status_code == 200 and answer.json()["photos_deleted"] == 1
    assert storage.photos == {}


# ---------- two people ----------


def test_one_user_never_sees_or_changes_the_other_ones_data(join, ai, storage):
    aya, omar = join(), join("omar@example.com")
    ai.result = face(spots=20)
    scan = aya.scan()
    aya.save(aya.top_picks())
    step = aya.step("Acne Treatment")

    assert omar.get("/me/scans")["scans"] == []
    assert omar.error("GET", f"/me/scans/{scan['id']}", 404) == "scan_not_found"
    assert omar.error("DELETE", f"/me/scans/{scan['id']}", 404) == "scan_not_found"
    assert omar.error("POST", f"/me/routine/steps/{step['id']}/log", 404) == "step_not_found"
    assert omar.get("/me/recommendations")["concerns"] == []
    assert omar.error("PUT", "/me/referral", 409, json={"choice": "continue"}) == "no_referral"

    omar.call("DELETE", "/me", 204, json={"password": PASSWORD})
    assert len(aya.get("/me/scans")["scans"]) == 1
    aya.tick_all()
