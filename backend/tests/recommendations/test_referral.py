"""Treatment steps after a dermatologist referral (decided 2026-11-30): paused until the user
answers, then pause or continue as they wish."""

from datetime import timedelta

import pytest
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.controllers import referral_controller
from app.models import Referral, Routine, RoutineStepPause
from app.repositories import referral_repository, routine_repository
from app.repositories.routine_pause_repository import paused_steps
from app.services import referral_service, routine_builder_service, scheduler_service
from app.services.local_time import user_today
from app.services.routine_service import is_paused, scheduled_steps, step_counts_on
from app.services.streak_service import compute_streak, day_statuses
from app.services.weekdays import EVERY_DAY
from tests.recommendations.conftest import add_scan
from tests.recommendations.test_save_routine import top_picks
from tests.routines.conftest import log, start_routine_on


def saved_routine(db: Session, user, **concerns: str) -> Routine:
    add_scan(db, user, **concerns)
    return routine_builder_service.save(db, user, top_picks(db, user)).routine


def new_scan(db: Session, user, **concerns: str) -> None:
    add_scan(db, user, **concerns)
    referral_service.refresh(db, user)
    db.commit()


def quiz(db: Session, user, **answers: str) -> None:
    user.profile.skin_quiz_answers = {"version": 3, "answers": answers}
    referral_service.refresh(db, user)
    db.commit()


def paused_titles(db: Session, user) -> set[str]:
    return {s.title for s in paused_steps(db, user.id, "referral")}


def treatments(routine: Routine) -> list:
    return [s for s in routine.steps if s.step_category == "treat"]


@pytest.fixture
def acne(db: Session, app_user) -> Routine:
    """A routine for moderate acne and mild wrinkles, saved 10 days ago."""
    routine = saved_routine(db, app_user, acne="moderate", wrinkles="mild")
    start_routine_on(db, routine, days_back=10)
    assert len(treatments(routine)) >= 2
    for step in treatments(routine):
        step.days_of_week = EVERY_DAY  # the tests must not depend on the weekday they run on
    db.flush()
    return routine


# ---------- what is paused ----------


def test_no_referral_without_a_reason(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="moderate")
    answer = client.get("/me/referral", headers=user_headers).json()
    assert answer == {
        "reasons": [], "choice": None, "needs_choice": False, "recommended": "pause",
        "paused_steps": [], "message": None,
    }  # fmt: skip
    assert db.scalar(select(func.count()).select_from(Referral)) == 0


def test_severe_acne_pauses_its_treatment_only(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe", wrinkles="mild")
    assert paused_titles(db, app_user) == {"Acne Treatment"}
    answer = client.get("/me/referral", headers=user_headers).json()
    assert [r["code"] for r in answer["reasons"]] == ["acne"]
    assert answer["needs_choice"] is True and answer["choice"] is None
    assert [s["title"] for s in answer["paused_steps"]] == ["Acne Treatment"]
    assert "recommend pausing" in answer["message"]


def test_the_base_routine_is_never_paused(db, app_user, acne):
    new_scan(db, app_user, acne="severe")
    paused = {s.id for s in paused_steps(db, app_user.id, "referral")}
    assert all(s.step_category == "treat" for s in acne.steps if s.id in paused)
    assert {"cleanse", "moisturize", "protect"} <= {
        s.step_category for s in scheduled_steps(acne, user_today(app_user))
    }


def test_severe_acne_also_pauses_pustules(db, app_user):
    saved_routine(db, app_user, acne="moderate", pustules="mild")
    new_scan(db, app_user, acne="severe", pustules="mild")
    assert {"Acne Treatment", "Spot Treatment"} <= paused_titles(db, app_user)


def test_the_quiz_answer_pauses_too(db, app_user, acne):
    quiz(db, app_user, severe_acne="yes")
    assert paused_titles(db, app_user) == {"Acne Treatment"}


def test_a_changing_spot_pauses_the_dark_spot_treatment(db, app_user):
    saved_routine(db, app_user, dark_spots="moderate", wrinkles="mild")
    before = {s.title for s in referral_repository.treatment_steps(db, app_user.id, {"dark_spots"})}
    assert before
    quiz(db, app_user, changing_spot="yes")
    assert paused_titles(db, app_user) == before
    assert "dermatologist soon" in referral_controller.get(db, app_user).reasons[0].message


def test_without_a_routine_there_is_nothing_to_choose(db, app_user, client, user_headers):
    new_scan(db, app_user, acne="severe")
    answer = client.get("/me/referral", headers=user_headers).json()
    assert [r["code"] for r in answer["reasons"]] == ["acne"]
    assert answer["needs_choice"] is False and answer["message"] is None


# ---------- paused steps ----------


def test_a_paused_step_cannot_be_ticked_and_is_shown_as_paused(
    db, app_user, acne, client, user_headers
):
    new_scan(db, app_user, acne="severe")
    (step,) = paused_steps(db, app_user.id, "referral")
    response = client.post(f"/me/routine/steps/{step.id}/log", headers=user_headers)
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "step_paused"
    day = client.get("/me/routine", headers=user_headers).json()
    shown = {s["id"]: s for s in day["morning"] + day["evening"]}
    assert shown[step.id]["paused"] is True and shown[step.id]["scheduled"] is False
    assert sum(s["paused"] for s in shown.values()) == 1


def test_paused_steps_are_not_needed_for_the_streak(db, app_user, acne):
    today = user_today(app_user)
    new_scan(db, app_user, acne="severe")
    log(db, app_user, [s.id for s in scheduled_steps(acne, today)], on=today)
    assert compute_streak(db, app_user, today).current_days == 1


def test_past_days_are_judged_as_they_were(db, app_user, acne):
    """Yesterday the treatment was needed and not done: pausing today does not repair it."""
    today = user_today(app_user)
    yesterday = today - timedelta(days=1)
    step = next(s for s in treatments(acne) if s.title == "Acne Treatment")
    done = [s.id for s in scheduled_steps(acne, yesterday) if s.id != step.id]
    log(db, app_user, done, on=yesterday)
    before = day_statuses(db, app_user, yesterday, yesterday)
    new_scan(db, app_user, acne="severe")
    assert day_statuses(db, app_user, yesterday, yesterday) == before


def test_future_days_of_the_calendar_leave_the_step_out(db, app_user, acne):
    new_scan(db, app_user, acne="severe")
    (step,) = paused_steps(db, app_user.id, "referral")
    today = user_today(app_user)
    assert step_counts_on(step, today - timedelta(days=1))
    assert not any(step_counts_on(step, today + timedelta(days=n)) for n in range(7))


def test_reminders_leave_paused_steps_out(db, app_user, acne):
    new_scan(db, app_user, acne="severe")
    db.commit()
    (_, routine), *_ = routine_repository.list_reminder_candidates(db)
    day = user_today(app_user)
    scheduled = {s.title for s in scheduled_steps(routine, day)}
    assert "Acne Treatment" not in scheduled and "Anti-Aging Treatment" in scheduled
    assert scheduler_service.scheduled_steps is scheduled_steps  # the reminders use the same rule


# ---------- the answer ----------


def choose(client, headers, choice):
    return client.put("/me/referral", json={"choice": choice}, headers=headers)


def test_pause_keeps_the_steps_paused(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    answer = choose(client, user_headers, "pause").json()
    assert answer["choice"] == "pause" and answer["needs_choice"] is False
    assert len(answer["paused_steps"]) == 1
    assert db.get(Referral, app_user.id).decided_at is not None


def test_continue_brings_the_steps_back_the_same_day(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    (step,) = paused_steps(db, app_user.id, "referral")
    answer = choose(client, user_headers, "continue").json()
    assert answer["choice"] == "continue" and answer["paused_steps"] == []
    assert answer["message"].startswith("You chose to continue")
    assert not is_paused(step, user_today(app_user))
    # paused and continued on one day: as if it had never been paused
    assert db.scalar(select(func.count()).select_from(RoutineStepPause)) == 0
    logged = client.post(f"/me/routine/steps/{step.id}/log", headers=user_headers)
    assert logged.status_code == 200


def test_a_pause_of_several_days_stays_in_the_history(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    (step,) = paused_steps(db, app_user.id, "referral")
    today = user_today(app_user)
    step.pauses[0].paused_on = today - timedelta(days=3)
    db.commit()
    choose(client, user_headers, "continue")
    days = [today - timedelta(days=n) for n in (4, 3, 1, 0)]
    assert [is_paused(step, d) for d in days] == [False, True, True, False]


def test_the_choice_can_be_changed(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    for choice, paused in (("continue", 0), ("pause", 1), ("continue", 0), ("pause", 1)):
        answer = choose(client, user_headers, choice).json()
        assert len(answer["paused_steps"]) == paused, choice
    (step,) = paused_steps(db, app_user.id, "referral")
    assert len(step.pauses) == 1


def test_pausing_again_on_the_day_it_was_continued_is_one_pause(db, app_user, acne, client,
                                                                user_headers):  # fmt: skip
    new_scan(db, app_user, acne="severe")
    (step,) = paused_steps(db, app_user.id, "referral")
    step.pauses[0].paused_on -= timedelta(days=3)
    db.commit()
    choose(client, user_headers, "continue")
    choose(client, user_headers, "pause")
    db.refresh(step)
    assert len(step.pauses) == 1 and step.pauses[0].resumed_on is None


def test_nothing_to_choose(client, user_headers, acne):
    response = choose(client, user_headers, "pause")
    assert response.status_code == 409
    assert response.json()["error"]["code"] == "no_referral"


@pytest.mark.parametrize("body", [{}, {"choice": "maybe"}, {"choice": "pause", "x": 1}])
def test_bad_answers(client, user_headers, body):
    assert client.put("/me/referral", json=body, headers=user_headers).status_code == 422


def test_a_token_is_needed(client):
    assert client.get("/me/referral").status_code == 401
    assert client.put("/me/referral", json={"choice": "pause"}).status_code == 401


# ---------- asking again ----------


def test_the_same_reason_never_asks_twice(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    choose(client, user_headers, "continue")
    new_scan(db, app_user, acne="severe")
    quiz(db, app_user, severe_acne="yes")
    assert paused_titles(db, app_user) == set()
    assert referral_service.state(db, app_user).choice == "continue"


def test_a_new_reason_asks_again_and_leaves_the_continued_steps(db, app_user, client, user_headers):
    saved_routine(db, app_user, acne="moderate", dark_spots="moderate")
    new_scan(db, app_user, acne="severe")
    choose(client, user_headers, "continue")
    quiz(db, app_user, changing_spot="yes")
    state = referral_service.state(db, app_user)
    assert state.needs_choice and state.reasons == ["acne", "changing_spot"]
    assert state.paused and "Acne Treatment" not in paused_titles(db, app_user)


def test_a_reason_that_comes_back_asks_again(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    choose(client, user_headers, "continue")
    new_scan(db, app_user, acne="moderate")
    new_scan(db, app_user, acne="severe")
    assert referral_service.state(db, app_user).needs_choice


def test_one_better_scan_does_not_restart_the_treatment(db, app_user, acne, client, user_headers):
    new_scan(db, app_user, acne="severe")
    choose(client, user_headers, "pause")
    new_scan(db, app_user, acne="mild")
    answer = client.get("/me/referral", headers=user_headers).json()
    assert answer["reasons"] == [] and len(answer["paused_steps"]) == 1
    assert "stay paused until" in answer["message"]
    assert choose(client, user_headers, "continue").json()["paused_steps"] == []


def test_saving_the_routine_starts_afresh(db, app_user, acne):
    new_scan(db, app_user, acne="severe", wrinkles="mild")
    routine = routine_builder_service.save(db, app_user, top_picks(db, app_user)).routine
    referral_service.refresh(db, app_user)
    assert "Acne Treatment" not in {s.title for s in routine.steps}
    assert referral_service.state(db, app_user).needs_choice is False


def test_continued_then_saved_without_the_treatment_shows_no_card(
    db, app_user, acne, client, user_headers
):
    """Found in the real run of 2026-12-09: after "continue" and a routine saved since then (no
    acne treatment proposed any more), Today still said "You chose to continue your treatment
    steps. You can still pause them" with nothing to pause. Now as for a user who saved the
    routine after the referral: no message, so no card (the alert of "Your skin today" stays)."""
    new_scan(db, app_user, acne="severe", wrinkles="mild")
    choose(client, user_headers, "continue")
    assert client.get("/me/referral", headers=user_headers).json()["message"].startswith(
        "You chose to continue"
    )
    routine_builder_service.save(db, app_user, top_picks(db, app_user))
    referral_service.refresh(db, app_user)
    db.commit()
    answer = client.get("/me/referral", headers=user_headers).json()
    assert answer["reasons"] and answer["choice"] == "continue"
    assert answer["message"] is None and answer["needs_choice"] is False


# ---------- every place the concerns change ----------


def test_the_quiz_endpoint_refreshes_the_referral(db, app_user, acne, client, user_headers):
    from app.services import skin_quiz_service

    answers = {q.id: q.options[0].id for q in skin_quiz_service.QUESTIONS}
    answers["severe_acne"] = "yes"
    response = client.post("/me/skin-quiz", json={"answers": answers}, headers=user_headers)
    assert response.status_code == 200, response.text
    assert "Acne Treatment" in paused_titles(db, app_user)


def test_deleting_the_severe_scan_removes_its_reason(db, app_user, acne, client, user_headers):
    scan = add_scan(db, app_user, acne="severe")
    scan.image_public_id = "another"
    referral_service.refresh(db, app_user)
    db.commit()
    assert client.delete(f"/me/scans/{scan.id}", headers=user_headers).status_code == 204
    answer = client.get("/me/referral", headers=user_headers).json()
    assert answer["reasons"] == [] and len(answer["paused_steps"]) == 1


def test_messages_never_diagnose(db, app_user, acne):
    new_scan(db, app_user, acne="severe")
    text = referral_controller.get(db, app_user).model_dump_json().lower()
    for word in ("disease", "diagnos", "cure", "healthy"):
        assert word not in text
