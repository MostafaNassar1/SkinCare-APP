"""A saved routine whose product became unsafe (pregnancy, allergy): paused without "continue"
(decided 2026-11-30)."""

from datetime import timedelta

import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Ingredient, Product, ProductIngredient, Routine, RoutineStepPause
from app.repositories.routine_pause_repository import paused_steps
from app.services import referral_service, routine_builder_service, skin_quiz_service
from app.services.local_time import user_today
from app.services.routine_service import is_paused, scheduled_steps
from app.services.streak_service import compute_streak, day_statuses
from app.services.weekdays import EVERY_DAY
from tests.recommendations.conftest import add_scan
from tests.recommendations.test_save_routine import top_picks
from tests.routines.conftest import log, start_routine_on

RETINOL_STEP = "Anti-Aging Treatment"


def every_day(db: Session, routine: Routine) -> Routine:
    for step in routine.steps:
        step.days_of_week = EVERY_DAY  # the tests must not depend on the weekday they run on
    db.flush()
    return routine


def save(db: Session, user, **overrides) -> Routine:
    saved = routine_builder_service.save(db, user, top_picks(db, user, **overrides)).routine
    db.commit()
    return every_day(db, saved)


@pytest.fixture
def routine(db: Session, app_user) -> Routine:
    """Mild wrinkles, retinol chosen, saved 10 days ago."""
    add_scan(db, app_user, wrinkles="mild")
    saved = save(db, app_user)
    start_routine_on(db, saved, days_back=10)
    assert RETINOL_STEP in {s.title for s in saved.steps}
    return saved


def unsafe(db: Session, user) -> set[str]:
    return {s.title for s in paused_steps(db, user.id, "safety")}


def pregnant(client, headers, value: bool) -> None:
    response = client.patch(
        "/me/profile", json={"is_pregnant_or_breastfeeding": value}, headers=headers
    )
    assert response.status_code == 200, response.text


def allergic(client, headers, *ids: int) -> None:
    body = {"ingredient_ids": list(ids), "other_allergies_notes": None}
    response = client.put("/me/allergies", json=body, headers=headers)
    assert response.status_code == 200, response.text


def ingredient_id(db: Session, name: str) -> int:
    return db.scalar(select(Ingredient.id).where(Ingredient.name == name))


def ingredients_of(db: Session, product_id: int) -> set[int]:
    query = select(ProductIngredient.ingredient_id).where(
        ProductIngredient.product_id == product_id
    )
    return set(db.scalars(query))


def paused_answer(client, headers) -> dict:
    return client.get("/me/routine/paused", headers=headers).json()


# ---------- pregnancy ----------


def test_nothing_is_paused_at_first(routine, client, user_headers):
    assert paused_answer(client, user_headers) == {"steps": [], "message": None}


def test_a_declared_pregnancy_pauses_the_retinol(db, app_user, routine, client, user_headers):
    pregnant(client, user_headers, True)
    assert unsafe(db, app_user) == {RETINOL_STEP}
    answer = paused_answer(client, user_headers)
    (step,) = answer["steps"]
    assert step["title"] == RETINOL_STEP and step["product_name"]
    assert {p["reason"] for p in step["problems"]} == {"pregnancy"}
    assert "not advised during pregnancy" in step["problems"][0]["message"]
    assert "Choose another product" in answer["message"]


def test_the_paused_step_says_where_to_choose_another_product(
    db, app_user, routine, client, user_headers
):
    """Screen 40 opens "choose another product" on the step's recommendation and shows the
    product's picture: both as GET /me/routine gives them for the same step."""
    retinol = next(s for s in routine.steps if s.title == RETINOL_STEP)
    db.get(Product, retinol.product_id).image_url = "https://pictures.test/retinol.jpg"
    db.flush()
    pregnant(client, user_headers, True)
    (step,) = paused_answer(client, user_headers)["steps"]
    day = client.get("/me/routine", headers=user_headers).json()
    same = next(s for s in day["morning"] + day["evening"] if s["id"] == step["id"])
    assert step["mapping_id"] is not None and step["mapping_id"] == same["mapping_id"]
    assert step["image_url"] == "https://pictures.test/retinol.jpg"
    assert same["product"]["image_url"] == step["image_url"]


def offered(client, headers) -> set[tuple[str, int]]:
    steps = client.get("/me/recommendations", headers=headers).json()["steps"]
    return {(s["time_of_day"], s["mapping_id"]) for s in steps}


def test_a_step_with_no_safe_product_left_can_only_be_removed(
    db, app_user, routine, client, user_headers
):
    """Found in the real run of 2026-12-09: every anti-aging product is a retinoid, so during a
    pregnancy the step is left out of the recommendations and "choose another product" opened an
    empty screen. The server now says there is nothing else to choose, and why."""
    pregnant(client, user_headers, True)
    (step,) = paused_answer(client, user_headers)["steps"]
    assert (step["time_of_day"], step["mapping_id"]) not in offered(client, user_headers)
    assert step["can_choose_another"] is False
    assert step["note"] == "None of our products for this step is safe for you now, so remove it."


def test_a_step_with_other_safe_products_can_choose_one(
    db, app_user, routine, client, user_headers
):
    cleanse = next(s for s in routine.steps if s.step_category == "cleanse")
    others = {
        p["id"]
        for s in client.get("/me/recommendations", headers=user_headers).json()["steps"]
        if s["mapping_id"] == cleanse.mapping_id
        for p in s["products"]
        if p["id"] != cleanse.product_id
    }
    # an ingredient of the chosen cleanser that another cleanser lacks: that one stays safe
    allergen = next(
        min(ingredients_of(db, cleanse.product_id) - ingredients_of(db, other))
        for other in sorted(others)
        if ingredients_of(db, cleanse.product_id) - ingredients_of(db, other)
    )
    allergic(client, user_headers, allergen)
    steps = paused_answer(client, user_headers)["steps"]
    step = next(s for s in steps if s["id"] == cleanse.id)
    assert (step["time_of_day"], step["mapping_id"]) in offered(client, user_headers)
    assert step["can_choose_another"] is True and step["note"] is None


def test_the_quiz_answer_pauses_it_too(db, app_user, routine, client, user_headers):
    answers = {q.id: q.options[0].id for q in skin_quiz_service.QUESTIONS}
    question = next(
        q
        for q in skin_quiz_service.QUESTIONS
        if skin_quiz_service.score(answers | {q.id: q.options[0].id}).is_pregnant_or_breastfeeding
        != skin_quiz_service.score(answers | {q.id: q.options[1].id}).is_pregnant_or_breastfeeding
    )
    for option in question.options:
        chosen = answers | {question.id: option.id}
        flag = skin_quiz_service.score(chosen).is_pregnant_or_breastfeeding
        client.post("/me/skin-quiz", json={"answers": chosen}, headers=user_headers)
        if flag is not None:
            assert (RETINOL_STEP in unsafe(db, app_user)) is flag


def test_an_unsafe_step_is_not_scheduled_and_cannot_be_ticked(
    db, app_user, routine, client, user_headers
):
    pregnant(client, user_headers, True)
    (step,) = paused_steps(db, app_user.id, "safety")
    response = client.post(f"/me/routine/steps/{step.id}/log", headers=user_headers)
    error = response.json()["error"]
    assert (response.status_code, error["code"]) == (409, "step_paused")
    assert error["details"] == {"reason": "safety"} and "not safe" in error["message"]
    day = client.get("/me/routine", headers=user_headers).json()
    shown = {s["id"]: s for s in day["morning"] + day["evening"]}
    assert shown[step.id]["paused"] is True and shown[step.id]["pause_reason"] == "safety"
    assert shown[step.id]["scheduled"] is False
    others = [s for i, s in shown.items() if i != step.id]
    assert all(s["pause_reason"] is None and s["scheduled"] for s in others)


def test_there_is_no_continue(db, app_user, routine, client, user_headers):
    pregnant(client, user_headers, True)
    response = client.put("/me/referral", json={"choice": "continue"}, headers=user_headers)
    assert response.status_code == 409
    assert unsafe(db, app_user) == {RETINOL_STEP}


def test_the_streak_does_not_need_it_and_past_days_do_not_change(
    db, app_user, routine, client, user_headers
):
    today = user_today(app_user)
    week = day_statuses(db, app_user, today - timedelta(days=7), today - timedelta(days=1))
    pregnant(client, user_headers, True)
    log(db, app_user, [s.id for s in scheduled_steps(routine, today)], on=today)
    assert compute_streak(db, app_user, today).current_days == 1
    later = day_statuses(db, app_user, today - timedelta(days=7), today - timedelta(days=1))
    assert later == week


def test_correcting_the_answer_brings_the_step_back(db, app_user, routine, client, user_headers):
    pregnant(client, user_headers, True)
    pregnant(client, user_headers, False)
    assert unsafe(db, app_user) == set()
    assert db.scalar(select(RoutineStepPause)) is None  # the same day: as if it never happened


def test_after_several_days_the_pause_stays_in_the_history(
    db, app_user, routine, client, user_headers
):
    pregnant(client, user_headers, True)
    (step,) = paused_steps(db, app_user.id, "safety")
    today = user_today(app_user)
    step.pauses[0].paused_on = today - timedelta(days=3)
    db.commit()
    pregnant(client, user_headers, False)
    days = [today - timedelta(days=n) for n in (4, 3, 1, 0)]
    assert [is_paused(step, d) for d in days] == [False, True, True, False]


def test_other_profile_changes_pause_nothing(db, app_user, routine, client, user_headers):
    client.patch("/me/profile", json={"full_name": "New Name"}, headers=user_headers)
    assert unsafe(db, app_user) == set()


def test_saving_with_safe_products_solves_it(db, app_user, routine, client, user_headers):
    pregnant(client, user_headers, True)
    new = save(db, app_user)
    assert RETINOL_STEP not in {s.title for s in new.steps}
    assert paused_answer(client, user_headers)["steps"] == []


# ---------- allergies ----------


def test_an_allergy_pauses_any_step_with_it_even_a_base_one(
    db, app_user, routine, client, user_headers
):
    by_ingredient: dict[int, set[str]] = {}
    for step in routine.steps:
        for i in ingredients_of(db, step.product_id):
            by_ingredient.setdefault(i, set()).add(step.title)
    base = {s.title for s in routine.steps if s.step_category != "treat"}
    chosen = next(i for i, titles in by_ingredient.items() if titles & base)
    allergic(client, user_headers, chosen)
    assert unsafe(db, app_user) == by_ingredient[chosen]
    problems = [p for s in paused_answer(client, user_headers)["steps"] for p in s["problems"]]
    assert {p["reason"] for p in problems} == {"allergy"}
    allergic(client, user_headers)
    assert unsafe(db, app_user) == set()


def test_removing_one_of_two_allergies_keeps_the_other_pause(
    db, app_user, routine, client, user_headers
):
    step = next(s for s in routine.steps if len(ingredients_of(db, s.product_id)) >= 2)
    first, second = sorted(ingredients_of(db, step.product_id))[:2]
    allergic(client, user_headers, first, second)
    allergic(client, user_headers, second)
    assert step.title in unsafe(db, app_user)


def test_a_fragrance_allergy_also_rules_out_essential_oils(db, app_user, client, user_headers):
    add_scan(db, app_user, wrinkles="mild")
    routine = save(db, app_user)
    oils = ingredient_id(db, "Essential Oils")
    step = routine.steps[0]
    db.add(ProductIngredient(product_id=step.product_id, ingredient_id=oils))
    db.commit()
    allergic(client, user_headers, ingredient_id(db, "Fragrance (Parfum)"))
    assert step.title in unsafe(db, app_user)


def test_an_unrelated_allergy_pauses_nothing(db, app_user, routine, client, user_headers):
    used = {i for s in routine.steps for i in ingredients_of(db, s.product_id)}
    other = db.scalar(select(Ingredient.id).where(Ingredient.id.not_in(used)))
    allergic(client, user_headers, other)
    assert unsafe(db, app_user) == set()


# ---------- the user's own product ----------


@pytest.fixture
def own(db: Session, app_user) -> Routine:
    add_scan(db, app_user, wrinkles="mild")
    retinol = ingredient_id(db, "Retinol")
    return save(db, app_user, anti_aging_treatment={
        "product_id": None, "own_product_name": "My retinol cream",
        "own_ingredient_ids": frozenset({retinol}),
    })  # fmt: skip


def test_an_own_product_is_paused_when_the_problem_is_new(
    db, app_user, own, client, user_headers
):
    pregnant(client, user_headers, True)
    (step,) = paused_answer(client, user_headers)["steps"]
    assert step["product_name"] == "My retinol cream"
    assert [p["ingredient"] for p in step["problems"]] == ["Retinol"]


def test_an_own_product_kept_after_the_warning_is_not_paused_again(
    db, app_user, own, client, user_headers
):
    app_user.profile.is_pregnant_or_breastfeeding = True
    step = next(s for s in own.steps if s.custom_product_name)
    db.commit()  # = saved again while pregnant, with the warning shown
    client.patch("/me/profile", json={"full_name": "Other"}, headers=user_headers)
    allergic(client, user_headers)
    pregnant(client, user_headers, True)
    assert unsafe(db, app_user) == set() and not is_paused(step, user_today(app_user))


def test_a_new_allergy_to_an_ingredient_already_accepted_is_a_new_problem(
    db, app_user, own, client, user_headers
):
    app_user.profile.is_pregnant_or_breastfeeding = True
    db.commit()  # kept after the pregnancy warning
    allergic(client, user_headers, ingredient_id(db, "Retinol"))
    assert unsafe(db, app_user) == {RETINOL_STEP}


# ---------- together with a dermatologist referral ----------


def test_continue_never_unlocks_an_unsafe_product(db, app_user, client, user_headers):
    add_scan(db, app_user, acne="moderate")
    routine = save(db, app_user)
    start_routine_on(db, routine, days_back=10)
    step = next(s for s in routine.steps if s.title == "Acne Treatment")
    allergic(client, user_headers, min(ingredients_of(db, step.product_id)))
    add_scan(db, app_user, acne="severe")
    referral_service.refresh(db, app_user)
    db.commit()
    assert {p.reason for p in step.pauses} == {"safety", "referral"}
    client.put("/me/referral", json={"choice": "continue"}, headers=user_headers)
    assert paused_steps(db, app_user.id, "referral") == []
    assert is_paused(step, user_today(app_user)) and step.title in unsafe(db, app_user)


def test_correcting_an_allergy_does_not_lift_the_referral(db, app_user, client, user_headers):
    add_scan(db, app_user, acne="moderate")
    routine = save(db, app_user)
    step = next(s for s in routine.steps if s.title == "Acne Treatment")
    add_scan(db, app_user, acne="severe")
    referral_service.refresh(db, app_user)
    allergic(client, user_headers, min(ingredients_of(db, step.product_id)))
    allergic(client, user_headers)
    assert unsafe(db, app_user) == set()
    assert [s.id for s in paused_steps(db, app_user.id, "referral")] == [step.id]


# ---------- limits ----------


def test_without_a_routine_nothing_happens(db, app_user, client, user_headers):
    pregnant(client, user_headers, True)
    assert paused_answer(client, user_headers) == {"steps": [], "message": None}


def test_another_users_routine_is_not_touched(db, app_user, routine, client):
    from app.core.security import create_access_token
    from app.models import User, UserProfile

    other = User(full_name="O", email="o@example.com", password_hash="x", email_verified=True,
                 profile=UserProfile())  # fmt: skip
    db.add(other)
    db.flush()
    headers = {"Authorization": f"Bearer {create_access_token(other.id, 'user')}"}
    pregnant(client, headers, True)
    assert unsafe(db, app_user) == set()
    assert paused_answer(client, headers)["steps"] == []


def test_a_token_is_needed(client):
    assert client.get("/me/routine/paused").status_code == 401
