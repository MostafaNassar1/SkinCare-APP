"""Ingredients on the admin website, and the safety refresh of everyone's saved routine."""

import time
from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor

import pytest
from fastapi import BackgroundTasks
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.controllers import admin_ingredients_controller, profile_controller
from app.db.session import SessionLocal
from app.models import (
    Admin,
    AuditLog,
    ConcernRecommendationMapping,
    Ingredient,
    IngredientConflict,
    Notification,
    Product,
    ProductIngredient,
    Routine,
    RoutineStep,
    RoutineStepIngredient,
    RoutineStepPause,
    User,
    UserAllergy,
    UserDevice,
    UserProfile,
)
from app.repositories.routine_pause_repository import paused_steps
from app.schemas.admin_content import IngredientUpdate
from app.schemas.profile import ProfileUpdate
from app.services import routine_builder_service
from tests.admin.conftest import add_admin, headers

NEW = {"name": "Kojic Acid", "kind": "active", "description": "Helps with uneven tone."}
FLAGGED = {"avoid_during_pregnancy": True}


def code(response) -> str:
    return response.json()["error"]["code"]


def ingredient(db: Session, name: str) -> Ingredient:
    return db.scalar(select(Ingredient).where(Ingredient.name == name))


def path(item: Ingredient) -> str:
    return f"/admin/ingredients/{item.id}"


@pytest.fixture
def as_mod(client, moderator: Admin):
    return lambda method, url, **kw: client.request(method, url, headers=headers(moderator), **kw)


def user_with(
    db: Session, product: Product | None, *, pregnant=True, own: Ingredient | None = None, n=1
) -> User:
    """A user whose saved routine is this product (or their own one, with `own` ticked) + a
    step that holds nothing."""
    person = User(
        full_name=f"User {n}", email=f"user{n}@example.com", password_hash="x",
        email_verified=True, profile=UserProfile(is_pregnant_or_breastfeeding=pregnant),
    )  # fmt: skip
    db.add(person)
    db.flush()
    common = {"step_category": "treat", "product_type": "Serum", "time_of_day": "evening"}
    step = RoutineStep(
        **common, step_order=1, title="Treatment",
        product_id=product.id if product else None,
        custom_product_name=None if product else "My serum",
    )  # fmt: skip
    other = RoutineStep(**common, step_order=2, title="Other", custom_product_name="Water")
    db.add(Routine(user_id=person.id, is_active=True, steps=[step, other]))
    db.flush()
    if own is not None:
        db.add(RoutineStepIngredient(routine_step_id=step.id, ingredient_id=own.id))
    db.commit()
    return person


def paused(db: Session, person: User) -> list[str]:
    return [s.title for s in paused_steps(db, person.id, "safety")]


@pytest.fixture
def niacinamide(db: Session) -> Ingredient:
    return ingredient(db, "Niacinamide")


@pytest.fixture
def serum(db: Session, niacinamide: Ingredient) -> Product:
    return db.scalar(
        select(Product)
        .join(ProductIngredient, ProductIngredient.product_id == Product.id)
        .where(ProductIngredient.ingredient_id == niacinamide.id)
        .order_by(Product.id)
    )


# ---------- Who may ----------


def test_only_admins(client, user_headers, niacinamide):
    calls = (("GET", "/admin/ingredients"), ("POST", "/admin/ingredients"),
             ("PATCH", path(niacinamide)), ("DELETE", path(niacinamide)))  # fmt: skip
    for method, url in calls:
        assert client.request(method, url).status_code == 401
        assert client.request(method, url, headers=user_headers).status_code == 401


def test_a_moderator_may_add_a_warning_but_not_remove_one(db, as_mod, as_boss, niacinamide):
    assert as_mod("PATCH", path(niacinamide), json=FLAGGED).status_code == 200

    refused = as_mod("PATCH", path(niacinamide), json={"avoid_during_pregnancy": False})
    assert (refused.status_code, code(refused)) == (403, "super_admin_required")
    db.refresh(niacinamide)
    assert niacinamide.avoid_during_pregnancy is True

    allowed = as_boss("PATCH", path(niacinamide), json={"avoid_during_pregnancy": False})
    assert allowed.json()["ingredient"]["avoid_during_pregnancy"] is False


def test_a_moderator_cannot_delete_a_warning_either(db, as_mod, as_boss):
    made = as_mod("POST", "/admin/ingredients", json=NEW | FLAGGED).json()
    url = f"/admin/ingredients/{made['id']}"
    assert code(as_mod("DELETE", url)) == "super_admin_required"
    assert as_boss("DELETE", url).status_code == 204


# ---------- List, add, edit, delete ----------


def test_the_list(db, as_mod, serum, niacinamide):
    response = as_mod("GET", "/admin/ingredients")
    items = {i["name"]: i for i in response.json()}
    query = select(func.count()).where(ProductIngredient.ingredient_id == niacinamide.id)
    assert items["Niacinamide"]["products"] == db.scalar(query) > 1
    assert items["Retinol"]["avoid_during_pregnancy"] is True
    assert {n for n, i in items.items() if i["protected"]} == {
        "Fragrance (Parfum)", "Essential Oils", "Retinol", "Retinal", "Retinyl Palmitate",
        "Adapalene", "Benzoyl Peroxide",
    }  # fmt: skip
    assert len(items) == db.scalar(select(func.count(Ingredient.id)))
    assert response.headers["Cache-Control"] == "no-store"

    serum.is_active = False
    db.commit()
    again = {i["name"]: i for i in as_mod("GET", "/admin/ingredients").json()}
    assert again["Niacinamide"]["products"] == items["Niacinamide"]["products"] - 1


def test_adding_one(db, as_mod, moderator):
    made = as_mod("POST", "/admin/ingredients", json=NEW | {"name": "  Kojic   Acid "})
    assert made.status_code == 201
    assert made.json() | {"id": 0} == NEW | {
        "id": 0, "avoid_during_pregnancy": False, "products": 0, "protected": False,
    }  # fmt: skip
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id) == ("ingredient.created", moderator.id)
    assert entry.details["after"]["name"] == "Kojic Acid"

    twice = as_mod("POST", "/admin/ingredients", json=NEW | {"name": "KOJIC acid"})
    assert (twice.status_code, code(twice)) == (409, "ingredient_exists")


@pytest.mark.parametrize(
    "wrong",
    [{"name": "  "}, {"name": "x" * 101}, {"name": "a\x00b"}, {"kind": "poison"},
     {"description": "x" * 501}, {"description": "a\x00b"}, {"safe": True}],
)  # fmt: skip
def test_wrong_values_are_refused(as_mod, wrong):
    assert as_mod("POST", "/admin/ingredients", json=NEW | wrong).status_code == 422


def test_editing_keeps_what_is_not_sent(db, as_mod, niacinamide):
    old = niacinamide.description
    answer = as_mod("PATCH", path(niacinamide), json={"name": "Vitamin B3"}).json()
    assert answer["impact"] is None
    assert answer["ingredient"]["name"] == "Vitamin B3"
    assert answer["ingredient"]["description"] == old

    cleared = as_mod("PATCH", path(niacinamide), json={"description": None}).json()
    assert cleared["ingredient"]["description"] is None
    entries = db.scalars(select(AuditLog).order_by(AuditLog.id)).all()
    assert [(e.details["before"], e.details["after"]) for e in entries] == [
        ({"name": "Niacinamide"}, {"name": "Vitamin B3"}),
        ({"description": old}, {"description": None}),
    ]


def test_nothing_changed_writes_nothing(db, as_mod, niacinamide):
    same = {"name": "Niacinamide", "avoid_during_pregnancy": False}
    assert as_mod("PATCH", path(niacinamide), json=same).status_code == 200
    assert db.scalar(select(func.count(AuditLog.id))) == 0


def test_a_taken_name_a_null_and_an_unknown_one(as_mod, niacinamide):
    assert code(as_mod("PATCH", path(niacinamide), json={"name": "retinol"})) == "ingredient_exists"
    # its own name in capitals is not "taken"
    own = as_mod("PATCH", path(niacinamide), json={"name": "NIACINAMIDE"})
    assert own.status_code == 200
    assert as_mod("PATCH", path(niacinamide), json={"name": None}).status_code == 422
    for method in ("PATCH", "DELETE"):
        missing = as_mod(method, "/admin/ingredients/999999", json={"name": "X"})
        assert (missing.status_code, code(missing)) == (404, "ingredient_not_found")


@pytest.mark.parametrize("name", ["Fragrance (Parfum)", "Essential Oils"])
def test_the_ingredients_the_filter_finds_by_name(db, as_boss, name):
    item = ingredient(db, name)
    assert code(as_boss("PATCH", path(item), json={"name": "Parfum"})) == "ingredient_protected"
    assert code(as_boss("DELETE", path(item))) == "ingredient_protected"
    assert as_boss("PATCH", path(item), json={"description": "Scent"}).status_code == 200


def use(db: Session, where: str, item: Ingredient, user: User) -> None:
    if where == "products":
        product_id = db.scalar(select(Product.id).limit(1))
        db.add(ProductIngredient(product_id=product_id, ingredient_id=item.id))
    elif where == "rules":
        db.scalar(select(ConcernRecommendationMapping).limit(1)).ingredient_id = item.id
    elif where == "conflicts":
        db.add(IngredientConflict(ingredient_a_id=ingredient(db, "Retinol").id,
                                  ingredient_b_id=item.id, reason="Too strong"))  # fmt: skip
    elif where == "allergies":
        db.add(UserAllergy(user_id=user.id, ingredient_id=item.id))
    elif where == "own_products":
        user_with(db, None, own=item)
    else:
        user_with(db, None)
        db.scalar(select(RoutineStep).limit(1)).ingredient_id = item.id
    db.commit()


@pytest.mark.parametrize(
    "where", ["products", "rules", "conflicts", "allergies", "own_products", "routines"]
)
def test_one_in_use_cannot_be_deleted(db, as_boss, app_user, where):
    item = Ingredient(name="Kojic Acid")
    db.add(item)
    db.flush()
    use(db, where, item, app_user)

    refused = as_boss("DELETE", path(item))

    assert (refused.status_code, code(refused)) == (409, "ingredient_in_use")
    assert refused.json()["error"]["details"] == {"used_by": [where]}
    assert ingredient(db, "Kojic Acid") is not None


def test_deleting_an_unused_one(db, as_mod):
    made = as_mod("POST", "/admin/ingredients", json=NEW).json()
    assert as_mod("DELETE", f"/admin/ingredients/{made['id']}").status_code == 204
    assert ingredient(db, "Kojic Acid") is None
    entry = db.scalar(select(AuditLog).where(AuditLog.action == "ingredient.deleted"))
    assert entry.details["before"]["name"] == "Kojic Acid"


# ---------- The safety refresh ----------


def test_the_admin_sees_the_number_before_anything_changes(db, as_mod, niacinamide, serum):
    people = [user_with(db, serum, n=n) for n in range(5)]

    asked = as_mod("PATCH", path(niacinamide), json=FLAGGED | {"description": "New"})

    assert (asked.status_code, code(asked)) == (409, "confirmation_needed")
    details = asked.json()["error"]["details"]
    assert (details["effect"], details["users"], details["steps"]) == ("pause", 5, 5)
    assert details["products"] > 1
    db.expire_all()
    assert niacinamide.avoid_during_pregnancy is False and niacinamide.description != "New"
    assert [paused(db, p) for p in people] == [[]] * 5
    for table in (AuditLog, Notification, RoutineStepPause):
        assert db.scalar(select(func.count(table.id))) == 0


def test_confirming_pauses_every_affected_routine(db, client, as_mod, niacinamide, serum):
    people = [user_with(db, serum, n=n) for n in range(5)]
    own = user_with(db, None, own=niacinamide, n=5)  # their own product, ticked
    not_pregnant = user_with(db, serum, pregnant=False, n=6)
    without_it = user_with(db, None, n=7)

    saved = as_mod("PATCH", path(niacinamide), json=FLAGGED | {"confirm": True})

    assert saved.status_code == 200
    assert saved.json()["impact"]["users"] == 6
    assert saved.json()["ingredient"]["avoid_during_pregnancy"] is True
    db.expire_all()
    assert [paused(db, p) for p in [*people, own]] == [["Treatment"]] * 6
    assert paused(db, not_pregnant) == paused(db, without_it) == []
    entry = db.scalar(select(AuditLog))
    assert entry.details["after"] == {"avoid_during_pregnancy": True}  # and not `confirm`


def test_removing_the_flag_brings_the_steps_back(db, as_boss, niacinamide, serum):
    person = user_with(db, serum)
    as_boss("PATCH", path(niacinamide), json=FLAGGED | {"confirm": True})
    removed = {"avoid_during_pregnancy": False}

    asked = as_boss("PATCH", path(niacinamide), json=removed)
    assert asked.json()["error"]["details"]["effect"] == "resume"
    db.expire_all()
    assert paused(db, person) == ["Treatment"]

    done = as_boss("PATCH", path(niacinamide), json=removed | {"confirm": True})
    assert done.json()["impact"]["effect"] == "resume"
    db.expire_all()
    assert paused(db, person) == []
    # told when it was paused, not again when it came back
    assert db.scalar(select(func.count(Notification.id))) == 1


def test_a_step_still_unsafe_for_another_reason_stays_paused(db, as_boss, niacinamide, serum):
    person = user_with(db, serum)
    as_boss("PATCH", path(niacinamide), json=FLAGGED | {"confirm": True})
    db.add(UserAllergy(user_id=person.id, ingredient_id=niacinamide.id))
    db.commit()

    removed = as_boss("PATCH", path(niacinamide), json={"avoid_during_pregnancy": False})

    assert removed.status_code == 200 and removed.json()["impact"] is None
    db.expire_all()
    assert paused(db, person) == ["Treatment"]


@pytest.mark.parametrize(("count", "shown"), [(1, None), (4, None), (5, 5)])
def test_a_small_group_is_never_given_as_a_number(db, as_mod, niacinamide, serum, count, shown):
    for n in range(count):
        user_with(db, serum, n=n)
    details = as_mod("PATCH", path(niacinamide), json=FLAGGED).json()["error"]["details"]
    assert (details["users"], details["steps"]) == (shown, shown)


def test_the_push_never_says_why(db, client, as_mod, niacinamide, serum, fake_fcm):
    person = user_with(db, serum)
    db.add(UserDevice(user_id=person.id, fcm_token="phone-1", platform="android"))
    db.commit()

    as_mod("PATCH", path(niacinamide), json=FLAGGED)
    assert fake_fcm.sent == []  # only asked
    as_mod("PATCH", path(niacinamide), json=FLAGGED | {"confirm": True})

    ((token, push),) = fake_fcm.sent
    assert token == "phone-1"
    text = f"{push.title} {push.body} {push.data}".lower()
    assert "paused" in text
    for private in ("pregnan", "breast", "allerg", "niacinamide", "unsafe"):
        assert private not in text
    note = db.scalar(select(Notification))
    assert (note.user_id, note.type) == (person.id, "routine_paused")


# ---------- At the same moment (real transactions) ----------


@pytest.fixture
def real() -> Generator[dict, None, None]:
    """One admin and one user with a routine holding a new ingredient, really saved."""
    with SessionLocal() as db:
        item = Ingredient(name="Race Acid")
        db.add(item)
        admin = add_admin(db, "Race Admin", "race@example.com", "super_admin")
        person = user_with(db, None, pregnant=False, own=item, n=99)
        ids = {"item": item.id, "admin": admin.id, "user": person.id}
    yield ids
    with SessionLocal() as db:
        db.execute(delete(User).where(User.id == ids["user"]))
        db.execute(delete(AuditLog).where(AuditLog.admin_id == ids["admin"]))
        db.execute(delete(Admin).where(Admin.id == ids["admin"]))
        db.execute(delete(Ingredient).where(Ingredient.id == ids["item"]))
        db.commit()


def flag(ids: dict) -> None:
    with SessionLocal() as db:
        admin_ingredients_controller.update(
            db, db.get(Admin, ids["admin"]), ids["item"],
            IngredientUpdate(avoid_during_pregnancy=True, confirm=True), BackgroundTasks(),
        )  # fmt: skip


def declare_pregnancy(ids: dict) -> None:
    with SessionLocal() as db:
        profile_controller.update_profile(
            db, db.get(User, ids["user"]), ProfileUpdate(is_pregnant_or_breastfeeding=True)
        )


@pytest.mark.parametrize("first", ["admin", "user"])
def test_a_pregnancy_declared_during_the_change_is_not_missed(real, monkeypatch, first):
    """Without the lock each side reads the other's old value, and nobody pauses the step."""
    service = admin_ingredients_controller.routine_safety_service
    refresh, everyone = service.refresh, service.change_for_everyone

    def slow_refresh(db, user, before):
        time.sleep(0.5 if first == "user" else 0)
        return refresh(db, user, before)

    def slow_everyone(*args):
        changes = everyone(*args)
        time.sleep(0.5 if first == "admin" else 0)  # done, not committed yet
        return changes

    monkeypatch.setattr(service, "refresh", slow_refresh)
    monkeypatch.setattr(service, "change_for_everyone", slow_everyone)
    jobs = [flag, declare_pregnancy] if first == "admin" else [declare_pregnancy, flag]
    with ThreadPoolExecutor(2) as pool:
        one = pool.submit(jobs[0], real)
        time.sleep(0.2)
        two = pool.submit(jobs[1], real)
        one.result(), two.result()

    with SessionLocal() as db:
        assert paused(db, db.get(User, real["user"])) == ["Treatment"]


def test_saving_a_routine_waits_for_the_change(real, monkeypatch):
    """The save must read the flag the admin is just setting, not the one before."""
    seen = []

    def concerns(db, user):  # the first thing the save reads
        seen.append(db.get(Ingredient, real["item"]).avoid_during_pregnancy)
        raise RuntimeError("far enough")

    record = admin_ingredients_controller.audit_service.record

    def slow_record(*args, **kwargs):
        record(*args, **kwargs)
        time.sleep(0.5)

    monkeypatch.setattr(admin_ingredients_controller.audit_service, "record", slow_record)
    monkeypatch.setattr(routine_builder_service.concern_service, "current_concerns", concerns)

    def save() -> None:
        with SessionLocal() as db, pytest.raises(RuntimeError):
            routine_builder_service.save(db, db.get(User, real["user"]), [])

    with ThreadPoolExecutor(2) as pool:
        change = pool.submit(flag, real)
        time.sleep(0.2)
        pool.submit(save).result()
        change.result()

    assert seen == [True]
