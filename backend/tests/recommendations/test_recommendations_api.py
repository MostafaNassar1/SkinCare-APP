"""GET /me/recommendations, PUT /me/routine and "I have it now"."""

import json

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models import Ingredient, Product, UserAllergy
from tests.recommendations.conftest import add_scan


def get_recommendations(client: TestClient, headers: dict) -> dict:
    response = client.get("/me/recommendations", headers=headers)
    assert response.status_code == 200, response.text
    return response.json()


def top_picks(recommendations: dict, **overrides: dict) -> list[dict]:
    """The body of PUT /me/routine choosing every Top pick; overrides by step title."""
    steps = []
    for step in recommendations["steps"]:
        choice = {"time_of_day": step["time_of_day"], "mapping_id": step["mapping_id"],
                  "product_id": step["products"][0]["id"] if step["products"] else None}  # fmt: skip
        key = step["title"].replace(" ", "_").replace("-", "_").lower()
        choice |= overrides.get(key, {})
        steps.append(choice)
    return steps


def save(client: TestClient, headers: dict, steps: list[dict]):
    return client.put("/me/routine", headers=headers, json={"steps": steps})


def product_id(db: Session, name: str) -> int:
    return db.scalar(select(Product.id).where(Product.name == name))


def ingredient_id(db: Session, name: str) -> int:
    return db.scalar(select(Ingredient.id).where(Ingredient.name == name))


def test_recommendations_need_a_login(client: TestClient):
    assert client.get("/me/recommendations").status_code == 401
    assert client.put("/me/routine", json={"steps": []}).status_code == 401


# ---------- GET /me/recommendations ----------


def test_recommendations_show_real_products_and_where_to_buy(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild")
    app_user.profile.skin_type = "oily"
    db.flush()

    body = get_recommendations(client, user_headers)

    assert [(c["name"], c["display_name"], c["severity"]) for c in body["concerns"]] == [
        ("acne", "Acne", "mild"),
        ("oiliness", "Oiliness", "mild"),
    ]
    acne = body["concerns"][0]
    assert acne["about"] and acne["routine_focus"] and acne["expect"] and acne["advice"] is None
    serum = next(s for s in body["steps"] if s["title"] == "Oil Control Serum")
    assert serum["concerns"] == ["oiliness"] and serum["days"] == [
        "mon", "tue", "wed", "thu", "fri", "sat", "sun"
    ]  # fmt: skip
    product = serum["products"][0]
    assert product["brand"] == "COSRX" and product["top_pick"] is True
    assert product["key_ingredients"] == ["Niacinamide 15%"]
    assert product["where_to_buy"] == {
        "label": "Available in pharmacies",
        "nearby_pharmacies_path": "/places/nearby?type=pharmacies",
    }
    assert "image_url" in product and product["directions"]
    treatment = next(s for s in body["steps"] if s["title"] == "Acne Treatment")
    assert [p["top_pick"] for p in treatment["products"]] == [True, False, False, False]
    assert body["disclaimer"] and body["skipped"] == [] and body["see_dermatologist"] == []


def test_recommendations_never_name_a_shop(client: TestClient, db: Session, app_user, user_headers):
    add_scan(db, app_user, acne="mild", wrinkles="mild", dark_spots="moderate", dryness="mild")

    text = json.dumps(get_recommendations(client, user_headers)).lower()

    assert not any(shop in text for shop in ("mazen", "drugstore", "skinsociety", "everyoung"))
    assert "source_url" not in text and "image_source_url" not in text


def test_skipped_steps_and_the_referral_are_explained(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, wrinkles="mild", acne="severe")
    app_user.profile.is_pregnant_or_breastfeeding = True
    db.flush()

    body = get_recommendations(client, user_headers)

    assert body["see_dermatologist"] == ["acne"]
    assert body["skipped"] == [
        {
            "time_of_day": "evening",
            "title": "Anti-Aging Treatment",
            "concerns": ["wrinkles"],
            "reason": "pregnancy",
            "message": "Not advised during pregnancy or breastfeeding, so this step is left out.",
        }
    ]


# ---------- PUT /me/routine ----------


def test_saving_the_top_picks_shows_the_products_on_the_routine(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild")
    steps = top_picks(get_recommendations(client, user_headers))

    response = save(client, user_headers, steps)

    assert response.status_code == 200, response.text
    body = response.json()
    assert body["warnings"] == []
    evening = {s["title"]: s for s in body["day"]["evening"]}
    assert evening["Acne Treatment"]["product"]["name"] == "Effaclar Duo+M"
    where = evening["Acne Treatment"]["product"]["where_to_buy"]
    assert where["label"] == "Available in pharmacies"
    assert evening["Acne Treatment"]["own_product_name"] is None
    # the routine screen shows the same thing afterwards
    day = client.get("/me/routine", headers=user_headers).json()
    assert day["evening"] == body["day"]["evening"]


def test_own_product_warnings(client: TestClient, db: Session, app_user, user_headers):
    add_scan(db, app_user, acne="mild")
    db.add(UserAllergy(user_id=app_user.id, ingredient_id=ingredient_id(db, "Propylene Glycol")))
    db.flush()
    own = {"product_id": None,
           "own_product": {"name": "  My Acne Gel ",
                           "ingredient_ids": [ingredient_id(db, "Propylene Glycol")]}}  # fmt: skip
    steps = top_picks(get_recommendations(client, user_headers), acne_treatment=own)

    body = save(client, user_headers, steps).json()

    assert body["warnings"] == [
        {
            "step_title": "Acne Treatment",
            "ingredient": "Propylene Glycol",
            "reason": "allergy",
            "message": "You told us you are allergic to Propylene Glycol.",
        }
    ]
    evening = {s["title"]: s for s in body["day"]["evening"]}
    assert evening["Acne Treatment"]["own_product_name"] == "My Acne Gel"
    assert evening["Acne Treatment"]["product"] is None


def test_clashing_choices_are_explained(client: TestClient, db: Session, app_user, user_headers):
    add_scan(db, app_user, acne="mild", wrinkles="mild")
    steps = top_picks(
        get_recommendations(client, user_headers),
        acne_treatment={"product_id": product_id(db, "Blemish Control Gel"),
                        "days": ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]},
        anti_aging_treatment={"days": ["mon", "wed", "fri"]},
    )  # fmt: skip

    response = save(client, user_headers, steps)

    assert response.status_code == 409
    error = response.json()["error"]
    assert error["code"] == "steps_conflict"
    assert set(error["details"]["steps"]) == {"Acne Treatment", "Anti-Aging Treatment"}
    # the refusal says why (the reason stored with the clash)
    reason = "Together they are too strong for your skin and can make it red, dry and sore."
    assert error["details"]["reason"] == reason
    assert error["message"] == (
        f"Acne Treatment cannot be used on the same evenings as Anti-Aging Treatment. {reason} "
        "Choose another product for one of them."
    )


def test_a_step_moved_to_other_nights_is_explained(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild", wrinkles="mild")
    own_retinol = {"product_id": None, "own_product": {"name": "Night Glow Retinol Cream",
                                   "ingredient_ids": [ingredient_id(db, "Retinol")]}}  # fmt: skip
    steps = top_picks(
        get_recommendations(client, user_headers),
        acne_treatment={"product_id": product_id(db, "Blemish Control Gel")},
        anti_aging_treatment=own_retinol,
    )

    body = save(client, user_headers, steps).json()

    assert body["kept_apart"] == [
        {
            "time_of_day": "evening",
            "step_title": "Acne Treatment",
            "product_name": "CeraVe Blemish Control Gel",
            "days": ["tue", "thu", "sat", "sun"],
            "apart_from": ["Night Glow Retinol Cream"],
            "reason": "Together they are too strong for your skin and can make it red, dry and "
            "sore.",
            "message": "CeraVe Blemish Control Gel is on Tuesday, Thursday, Saturday and Sunday: "
            "never on the same evening as Night Glow Retinol Cream. Together they are too strong "
            "for your skin and can make it red, dry and sore.",
        }
    ]


def test_chosen_days_are_saved(client: TestClient, db: Session, app_user, user_headers):
    add_scan(db, app_user, wrinkles="mild")
    steps = top_picks(get_recommendations(client, user_headers),
                      anti_aging_treatment={"days": ["tue", "sat"]})  # fmt: skip

    body = save(client, user_headers, steps).json()

    evening = {s["title"]: s for s in body["day"]["evening"]}
    assert evening["Anti-Aging Treatment"]["days"] == ["tue", "sat"]


@pytest.mark.parametrize(
    ("change", "status", "code"),
    [("both_products", 422, "validation_error"), ("unknown_day", 422, "validation_error"),
     ("extra_field", 422, "validation_error"), ("unknown_step", 422, "unknown_step"),
     ("no_steps", 422, "empty_routine")],
)  # fmt: skip
def test_invalid_routines_are_refused(client: TestClient, user_headers, change, status, code):
    steps = top_picks(get_recommendations(client, user_headers))
    if change == "both_products":
        steps[0]["own_product"] = {"name": "Mine"}
    elif change == "unknown_day":
        steps[0]["days"] = ["someday"]
    elif change == "extra_field":
        steps[0]["price"] = 3
    elif change == "unknown_step":
        steps[0]["mapping_id"] = 99999
    else:
        steps = []

    response = save(client, user_headers, steps)

    assert response.status_code == status
    assert response.json()["error"]["code"] == code


# ---------- "I don't have it yet" ----------


def test_waiting_for_a_product_then_i_have_it_now(client: TestClient, user_headers):
    steps = top_picks(get_recommendations(client, user_headers), sunscreen={"has_product": False})
    day = save(client, user_headers, steps).json()["day"]
    sunscreen = next(s for s in day["morning"] if s["title"] == "Sunscreen")
    assert sunscreen["needs_product"] is True and sunscreen["scheduled"] is False
    assert day["scheduled_count"] == 4  # the sunscreen is not counted yet

    tick = client.post(f"/me/routine/steps/{sunscreen['id']}/log", headers=user_headers)
    assert tick.status_code == 409 and tick.json()["error"]["code"] == "product_not_ready"

    ready = client.post(f"/me/routine/steps/{sunscreen['id']}/product-ready", headers=user_headers)

    assert ready.status_code == 200
    sunscreen = next(s for s in ready.json()["morning"] if s["title"] == "Sunscreen")
    assert sunscreen["needs_product"] is False and sunscreen["scheduled"] is True
    assert ready.json()["scheduled_count"] == 5
    tick = client.post(f"/me/routine/steps/{sunscreen['id']}/log", headers=user_headers)
    assert tick.status_code == 200


def test_product_ready_only_for_the_users_own_steps(client: TestClient, user_headers):
    response = client.post("/me/routine/steps/99999/product-ready", headers=user_headers)

    assert response.status_code == 404
    assert response.json()["error"]["code"] == "step_not_found"


# ---------- what the app needs to show and edit the routine (Phase 5 Step 1) ----------


def test_each_concern_says_where_it_came_from(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild", oiliness="moderate")
    app_user.profile.skin_type = "dry"  # the quiz: dryness only
    db.flush()

    concerns = {c["name"]: c for c in get_recommendations(client, user_headers)["concerns"]}

    assert concerns["acne"]["sources"] == ["photo"]
    assert concerns["oiliness"]["sources"] == ["photo"]
    assert concerns["dryness"]["sources"] == ["quiz"]

    app_user.profile.skin_type = "oily"  # now the quiz reports oiliness too (mild)
    db.flush()
    concerns = {c["name"]: c for c in get_recommendations(client, user_headers)["concerns"]}
    assert concerns["oiliness"]["sources"] == ["photo", "quiz"]
    assert concerns["oiliness"]["severity"] == "moderate"  # the more severe answer still wins


def edit_body(day: dict) -> list[dict]:
    """PUT /me/routine rebuilt from GET /me/routine alone, as the app's edit screen does."""
    steps = []
    for step in day["morning"] + day["evening"]:
        choice = {"time_of_day": step["time_of_day"], "mapping_id": step["mapping_id"],
                  "has_product": not step["needs_product"], "days": step["days"]}  # fmt: skip
        if step["own_product_name"] is not None:
            choice["own_product"] = {
                "name": step["own_product_name"],
                "ingredient_ids": [i["id"] for i in step["own_product_ingredients"]],
            }
        else:
            choice["product_id"] = step["product"]["id"]
        steps.append(choice)
    return steps


def test_the_saved_routine_can_be_sent_back_unchanged(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild", wrinkles="mild")
    pg, niacinamide = ingredient_id(db, "Propylene Glycol"), ingredient_id(db, "Niacinamide")
    db.add(UserAllergy(user_id=app_user.id, ingredient_id=pg))
    db.flush()
    recommendations = get_recommendations(client, user_headers)
    own = {"product_id": None,
           "own_product": {"name": "My Acne Gel", "ingredient_ids": [pg, niacinamide]}}  # fmt: skip
    first = save(client, user_headers, top_picks(recommendations, acne_treatment=own)).json()

    day = client.get("/me/routine", headers=user_headers).json()
    saved = day["morning"] + day["evening"]
    # every step names the recommendation it was saved from
    recommended = sorted((s["time_of_day"], s["mapping_id"]) for s in recommendations["steps"])
    assert sorted((s["time_of_day"], s["mapping_id"]) for s in saved) == recommended
    # the own product keeps what the user ticked, by name for the screen
    acne = next(s for s in saved if s["title"] == "Acne Treatment")
    assert acne["own_product_ingredients"] == sorted(
        [{"id": pg, "name": "Propylene Glycol"}, {"id": niacinamide, "name": "Niacinamide"}],
        key=lambda i: i["name"],
    )
    assert all(s["own_product_ingredients"] == [] for s in saved if s["product"])

    again = save(client, user_headers, edit_body(day))

    assert again.status_code == 200, again.text
    # nothing was lost: the same warning, the same steps, products and days
    assert again.json()["warnings"] == first["warnings"] != []
    def shown(d):
        return [{k: v for k, v in s.items() if k not in ("id", "done")}
                for s in d["morning"] + d["evening"]]  # fmt: skip
    assert shown(again.json()["day"]) == shown(day)


# ---------- the live check of the own-product screen (Phase 5 Step 1, option A) ----------


def check(client: TestClient, headers: dict, ids: list[int]):
    return client.post("/me/routine/own-product-check", headers=headers,
                       json={"ingredient_ids": ids})  # fmt: skip


def test_own_product_check_needs_a_login(client: TestClient):
    assert client.post("/me/routine/own-product-check", json={"ingredient_ids": []}).status_code == 401


def test_own_product_check_warns_while_ticking(
    client: TestClient, db: Session, app_user, user_headers
):
    fragrance = ingredient_id(db, "Fragrance (Parfum)")
    oils, retinol = ingredient_id(db, "Essential Oils"), ingredient_id(db, "Retinol")
    niacinamide = ingredient_id(db, "Niacinamide")
    db.add(UserAllergy(user_id=app_user.id, ingredient_id=fragrance))
    app_user.profile.is_pregnant_or_breastfeeding = True
    db.flush()

    response = check(client, user_headers, [niacinamide, oils, retinol, fragrance])

    assert response.status_code == 200, response.text
    warnings = {w["ingredient"]: w for w in response.json()["warnings"]}
    assert set(warnings) == {"Fragrance (Parfum)", "Essential Oils", "Retinol"}
    assert warnings["Retinol"]["reason"] == "pregnancy"
    # a fragrance allergy also rules out essential oils (the rule the app must never copy)
    assert warnings["Essential Oils"]["reason"] == "allergy"
    assert warnings["Fragrance (Parfum)"]["message"] == (
        "You told us you are allergic to Fragrance (Parfum)."
    )
    assert check(client, user_headers, [niacinamide]).json() == {"warnings": []}
    assert check(client, user_headers, []).json() == {"warnings": []}


def test_own_product_check_gives_the_same_warnings_as_the_save(
    client: TestClient, db: Session, app_user, user_headers
):
    add_scan(db, app_user, acne="mild")
    pg, retinol = ingredient_id(db, "Propylene Glycol"), ingredient_id(db, "Retinol")
    db.add(UserAllergy(user_id=app_user.id, ingredient_id=pg))
    app_user.profile.is_pregnant_or_breastfeeding = True
    db.flush()
    own = {"product_id": None,
           "own_product": {"name": "My Gel", "ingredient_ids": [pg, retinol]}}  # fmt: skip

    live = check(client, user_headers, [pg, retinol]).json()["warnings"]
    saved = save(
        client, user_headers, top_picks(get_recommendations(client, user_headers), acne_treatment=own)
    ).json()["warnings"]

    assert [{k: w[k] for k in ("ingredient", "reason", "message")} for w in saved] == live


def test_own_product_check_refuses_unknown_or_too_many_ingredients(
    client: TestClient, user_headers
):
    unknown = check(client, user_headers, [999999])
    assert unknown.status_code == 422
    assert unknown.json()["error"]["code"] == "unknown_ingredient"
    assert check(client, user_headers, list(range(1, 52))).status_code == 422
