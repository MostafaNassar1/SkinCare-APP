import pytest
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.models import User
from app.services.skin_quiz_service import QUESTIONS, QUIZ_VERSION

# a complete set of answers; each test changes only what it needs
NORMAL = {
    "after_washing": "comfortable",
    "midday_shine": "none",
    "flaking": "rarely",
    "pores": "barely",
    "reactions": "never",
    "redness": "rarely",
    "dark_patches": "none",
    "changing_spot": "no",
    "severe_acne": "no",
    "sun": "type_3",
    "pregnancy": "no",
}


def submit(client: TestClient, headers: dict, **changes):
    return client.post("/me/skin-quiz", headers=headers, json={"answers": NORMAL | changes})


# ---------- The questions ----------


def test_quiz_lists_its_questions_without_login(client: TestClient):
    response = client.get("/skin-quiz")

    assert response.status_code == 200
    body = response.json()
    assert body["version"] == QUIZ_VERSION
    assert [q["id"] for q in body["questions"]] == [
        "after_washing", "midday_shine", "flaking", "pores", "reactions", "redness",
        "dark_patches", "changing_spot", "severe_acne", "sun", "pregnancy",
    ]  # fmt: skip
    sun = next(q for q in body["questions"] if q["id"] == "sun")
    assert len(sun["options"]) == 6  # one per Fitzpatrick type


def test_scoring_weights_are_not_sent_to_the_app(client: TestClient):
    option = client.get("/skin-quiz").json()["questions"][0]["options"][0]
    assert option.keys() == {"id", "label"}


def test_option_ids_are_unique_within_each_question():
    for question in QUESTIONS:
        ids = [option.id for option in question.options]
        assert len(ids) == len(set(ids)), question.id


# ---------- Skin type rules, as typical people ----------


@pytest.mark.parametrize(
    ("answers", "skin_type"),
    [
        # shiny all day, open pores everywhere
        (
            {"after_washing": "all_shiny", "midday_shine": "everywhere",
             "pores": "nose_and_cheeks"},
            "oily",
        ),
        # tight after washing, never shiny, flaky
        ({"after_washing": "tight", "midday_shine": "none", "flaking": "often"}, "dry"),
        # oily T-zone only, rest comfortable
        (
            {"after_washing": "t_zone_shiny", "midday_shine": "t_zone", "pores": "nose"},
            "combination",
        ),
        # oily T-zone with flaky cheeks: still combination
        (
            {"after_washing": "t_zone_shiny", "midday_shine": "t_zone", "flaking": "often",
             "pores": "nose"},
            "combination",
        ),
        # nothing stands out
        ({}, "normal"),
        # frequent reactions decide over everything else (safety first)
        (
            {"reactions": "often", "after_washing": "all_shiny", "midday_shine": "everywhere",
             "pores": "nose_and_cheeks"},
            "sensitive",
        ),
        # occasional reactions do not make skin "sensitive"
        ({"reactions": "sometimes"}, "normal"),
    ],
)  # fmt: skip
def test_skin_type(client: TestClient, user_headers, answers, skin_type):
    response = submit(client, user_headers, **answers)

    assert response.status_code == 200
    assert response.json()["skin_type"] == skin_type


def test_profile_shows_the_skin_type_label_after_the_quiz(
    client: TestClient, user_headers
):
    submit(client, user_headers, after_washing="all_shiny", midday_shine="everywhere",
           pores="nose_and_cheeks")  # fmt: skip
    skin = client.get("/me/profile", headers=user_headers).json()["skin"]

    assert skin["skin_type"] == "oily"
    assert skin["skin_type_label"] == "Oily"


@pytest.mark.parametrize("fitzpatrick", [1, 2, 3, 4, 5, 6])
def test_sun_answer_gives_the_fitzpatrick_type(client: TestClient, user_headers, fitzpatrick):
    body = submit(client, user_headers, sun=f"type_{fitzpatrick}").json()
    assert body["fitzpatrick_scale"] == fitzpatrick


def test_scores_are_shown(client: TestClient, user_headers):
    body = submit(client, user_headers, after_washing="tight", flaking="often").json()
    assert (body["oil_score"], body["dry_score"]) == (0, 5)


# ---------- Saving ----------


def test_result_and_answers_are_saved(
    client: TestClient, db: Session, user_headers, app_user: User
):
    submit(client, user_headers, after_washing="tight", midday_shine="none", flaking="often")

    profile = db.get(User, app_user.id).profile
    db.refresh(profile)
    assert profile.skin_type == "dry"
    assert profile.fitzpatrick_scale == 3
    assert profile.skin_quiz_completed_at is not None
    assert profile.skin_quiz_answers["version"] == QUIZ_VERSION
    assert profile.skin_quiz_answers["answers"]["flaking"] == "often"
    skin = client.get("/me/profile", headers=user_headers).json()["skin"]
    assert skin["skin_type"] == "dry"


def test_retaking_the_quiz_replaces_the_result(client: TestClient, user_headers):
    submit(client, user_headers, after_washing="tight", flaking="often", midday_shine="none")
    body = submit(client, user_headers, after_washing="all_shiny", midday_shine="everywhere",
                  pores="nose_and_cheeks").json()  # fmt: skip

    assert body["skin_type"] == "oily"


# ---------- Pregnancy question ----------


def test_yes_and_no_set_the_pregnancy_flag(client: TestClient, user_headers):
    assert submit(client, user_headers, pregnancy="yes").json()["is_pregnant_or_breastfeeding"]
    assert not submit(client, user_headers, pregnancy="no").json()["is_pregnant_or_breastfeeding"]


@pytest.mark.parametrize("before", [True, False])
def test_prefer_not_to_say_leaves_the_flag_unchanged(client: TestClient, user_headers, before):
    client.patch("/me/profile", headers=user_headers, json={"is_pregnant_or_breastfeeding": before})

    body = submit(client, user_headers, pregnancy="prefer_not").json()

    assert body["is_pregnant_or_breastfeeding"] is before


# ---------- Invalid answers ----------


def error_fields(response) -> set[str]:
    assert response.status_code == 422
    return {detail["field"] for detail in response.json()["error"]["details"]}


def test_missing_answers_are_listed(client: TestClient, user_headers):
    answers = {key: value for key, value in NORMAL.items() if key not in {"sun", "pores"}}
    response = client.post("/me/skin-quiz", headers=user_headers, json={"answers": answers})

    assert error_fields(response) == {"answers.sun", "answers.pores"}


def test_option_of_another_question_is_rejected(client: TestClient, user_headers):
    assert error_fields(submit(client, user_headers, flaking="type_3")) == {"answers.flaking"}


def test_unknown_question_is_rejected(client: TestClient, user_headers):
    assert error_fields(submit(client, user_headers, favourite_colour="blue")) == {
        "answers.favourite_colour"
    }


def test_invalid_answers_save_nothing(client: TestClient, user_headers):
    submit(client, user_headers, sun="type_9")
    assert client.get("/me/profile", headers=user_headers).json()["skin"]["skin_type"] is None


def test_submitting_requires_login(client: TestClient):
    assert client.post("/me/skin-quiz", json={"answers": NORMAL}).status_code == 401


# ---------- Redness (quiz v2) ----------


@pytest.mark.parametrize(
    ("answer", "redness"),
    [("rarely", None), ("sometimes", "mild"), ("often", "moderate"),
     ("most_of_the_time", "severe")],
)  # fmt: skip
def test_redness_answer_gives_the_redness_concern(
    client: TestClient, user_headers: dict, answer, redness
):
    response = submit(client, user_headers, redness=answer)

    assert response.status_code == 200
    assert response.json()["redness"] == redness


def test_redness_is_separate_from_reactions_to_products(client: TestClient, user_headers: dict):
    body = submit(client, user_headers, reactions="often", redness="rarely").json()

    assert body["skin_type"] == "sensitive" and body["redness"] is None


def test_the_redness_question_is_required(client: TestClient, user_headers: dict):
    answers = {k: v for k, v in NORMAL.items() if k != "redness"}

    response = client.post("/me/skin-quiz", headers=user_headers, json={"answers": answers})

    assert response.status_code == 422
    fields = [d["field"] for d in response.json()["error"]["details"]]
    assert fields == ["answers.redness"]


def test_v1_answers_have_no_redness():
    from app.services.skin_quiz_service import redness_from_saved

    v1 = {"version": 1, "answers": {k: v for k, v in NORMAL.items() if k != "redness"}}

    assert redness_from_saved(v1) is None
    assert redness_from_saved(None) is None
    assert redness_from_saved({"version": 2, "answers": NORMAL | {"redness": "often"}}) == (
        "moderate"
    )


# ---------- Dark patches, changing spot, severe acne (quiz v3) ----------


@pytest.mark.parametrize(
    ("answer", "severity"),
    [("none", None), ("few", "mild"), ("clear", "moderate"), ("large", "severe")],
)
def test_dark_patches_answer_gives_the_dark_spots_concern(
    client: TestClient, user_headers: dict, answer, severity
):
    body = submit(client, user_headers, dark_patches=answer).json()

    assert body["dark_spots"] == severity
    assert body["changing_spot"] is False and body["severe_acne"] is False


@pytest.mark.parametrize("question", ["changing_spot", "severe_acne"])
def test_the_referral_questions_are_independent(client: TestClient, user_headers: dict, question):
    body = submit(client, user_headers, **{question: "yes"}).json()

    other = {"changing_spot": "severe_acne", "severe_acne": "changing_spot"}[question]
    assert body[question] is True and body[other] is False
    assert body["dark_spots"] is None and body["redness"] is None


@pytest.mark.parametrize("question", ["dark_patches", "changing_spot", "severe_acne"])
def test_the_v3_questions_are_required(client: TestClient, user_headers: dict, question):
    answers = {k: v for k, v in NORMAL.items() if k != question}

    response = client.post("/me/skin-quiz", headers=user_headers, json={"answers": answers})

    assert error_fields(response) == {f"answers.{question}"}


def test_the_profile_says_when_the_quiz_must_be_retaken(
    client: TestClient, db: Session, user_headers: dict, app_user: User
):
    def up_to_date() -> bool:
        return client.get("/me/profile", headers=user_headers).json()["skin"][
            "skin_quiz_up_to_date"
        ]

    assert up_to_date() is False  # never taken
    submit(client, user_headers)
    assert up_to_date() is True
    profile = db.get(User, app_user.id).profile
    profile.skin_quiz_answers = {"version": 2, "answers": {"redness": "often"}}
    db.flush()
    assert up_to_date() is False


def test_older_answers_give_none_of_the_v3_results():
    from app.services import skin_quiz_service as quiz

    v2 = {"version": 2, "answers": {"redness": "often"}}

    for saved in (None, {}, v2):
        assert quiz.dark_spots_from_saved(saved) is None
        assert quiz.severe_acne_from_saved(saved) is False
        assert quiz.changing_spot_from_saved(saved) is False


# ---------- The result in words (Phase 4 Step 6: the app hard-codes no text) ----------


def test_summary_of_a_normal_skin(client: TestClient, user_headers):
    summary = submit(client, user_headers).json()["summary"]

    assert summary["skin_type_label"] == "Normal"
    assert summary["skin_type_description"]
    assert summary["skin_tone_label"] == "Type 3"
    assert "Fitzpatrick" in summary["skin_tone_description"]
    assert summary["concerns"] == []
    assert summary["dermatologist_message"] is None
    assert summary["changing_spot_warning"] is None


def test_summary_lists_the_concerns_found_most_severe_first(client: TestClient, user_headers):
    summary = submit(
        client,
        user_headers,
        after_washing="all_shiny",
        midday_shine="everywhere",
        redness="often",  # moderate
        dark_patches="few",  # mild
    ).json()["summary"]

    assert summary["skin_type_label"] == "Oily"
    assert summary["concerns"] == [
        {"name": "redness", "display_name": "Redness", "severity": "moderate"},
        {"name": "dark_spots", "display_name": "Dark spots", "severity": "mild"},
        {"name": "oiliness", "display_name": "Oiliness", "severity": "mild"},
    ]
    assert summary["dermatologist_message"] is None


def test_summary_of_severe_acne_refers_to_a_dermatologist(client: TestClient, user_headers):
    summary = submit(client, user_headers, severe_acne="yes").json()["summary"]

    assert summary["concerns"][0] == {"name": "acne", "display_name": "Acne", "severity": "severe"}
    assert "dermatologist" in summary["dermatologist_message"]


def test_summary_of_a_changing_spot_warns_first(client: TestClient, user_headers):
    summary = submit(client, user_headers, changing_spot="yes").json()["summary"]

    assert "dermatologist" in summary["changing_spot_warning"]
    assert summary["dermatologist_message"] is None  # no severe concern: one message is enough


def test_every_skin_type_has_words():
    from app.models.choices import SKIN_TYPES
    from app.services.skin_summary_service import SKIN_TYPES as WORDS

    assert set(WORDS) == set(SKIN_TYPES)
    for label, description in WORDS.values():
        assert label and description
        for banned in ("disease", "diagnos", "cure", "healthy skin"):
            assert banned not in description.lower()
