"""The rules agreed on 2026-11-30 (numbers in ml/DATASETS.md)."""

import pytest

from app.services.scan_rules import FoundConcern, find_concerns, real_spots, sure_type
from tests.scans.conftest import analysis, spot
from tests.skin_ai.test_skin_ai import PIMPLES


def concerns(*spots, **options) -> dict[str, FoundConcern]:
    return find_concerns(analysis(spots, **options), PIMPLES)


@pytest.mark.parametrize(("size", "real"), [(20, True), (130, True), (131, False), (170, False)])
def test_spots_wider_than_13_percent_of_the_face_are_ignored(size, real):
    """The face is 1,000 px wide."""
    assert len(real_spots(analysis([spot(size=size)]))) == real


def test_a_huge_box_does_not_make_acne():
    assert concerns(spot(), spot(), spot(size=160)) == {}


@pytest.mark.parametrize("count", [0, 1, 2])
def test_fewer_than_three_drawn_spots_are_not_acne(count):
    assert concerns(*[spot()] * count) == {}


def test_three_drawn_spots_anywhere_are_acne():
    found = concerns(spot(x=400, y=700), spot(x=900, y=1700), spot(x=1200, confidence=0.8))
    assert found == {"acne": FoundConcern("mild", pytest.approx(0.6))}


def test_faint_spots_alone_are_never_acne():
    assert concerns(*[spot(confidence=0.15)] * 40) == {}


@pytest.mark.parametrize(
    ("faint", "level"), [(0, "mild"), (11, "mild"), (12, "moderate"), (66, "moderate"),
                         (67, "severe")]
)  # fmt: skip
def test_faint_spots_count_for_the_level(faint, level):
    found = concerns(*[spot()] * 3, *[spot(confidence=0.15)] * faint)
    assert found["acne"].severity == level
    assert found["acne"].confidence == pytest.approx(0.5)  # of the drawn ones


@pytest.mark.parametrize(
    ("type", "concern"), [("whitehead", "whiteheads"), ("pustule", "pustules")]
)
def test_two_spots_of_a_sure_type(type, concern):
    found = concerns(spot(), spot(type=type, sure=0.6), spot(type=type, sure=0.8))
    assert found[concern] == FoundConcern("mild", pytest.approx(0.7))


@pytest.mark.parametrize("type", ["whitehead", "pustule"])
def test_one_spot_or_an_unsure_type_is_not_a_type_concern(type):
    assert set(concerns(spot(), spot(), spot(type=type))) == {"acne"}
    assert set(concerns(spot(), spot(type=type), spot(type=type, sure=0.59))) == {"acne"}


def test_faint_spots_give_no_type():
    faint = spot(type="pustule", confidence=0.15)
    assert set(concerns(spot(), spot(), spot(), faint, faint)) == {"acne"}


def test_two_whiteheads_without_acne_are_no_concern():
    assert concerns(spot(type="whitehead"), spot(type="whitehead")) == {}


def test_papules_are_just_acne():
    assert set(concerns(*[spot(type="papule", sure=0.99)] * 5)) == {"acne"}


@pytest.mark.parametrize(("count", "level"), [(3, "mild"), (20, "moderate"), (80, "moderate")])
def test_types_follow_the_acne_level_but_are_never_severe(count, level):
    found = concerns(*[spot(type="whitehead")] * count)
    assert found["whiteheads"].severity == level
    assert found["acne"].severity == ("severe" if count == 80 else level)


@pytest.mark.parametrize("level", ["mild", "moderate"])
def test_wrinkles(level):
    assert concerns(percent=3.0, level=level) == {"wrinkles": FoundConcern(level, 0.8)}


@pytest.mark.parametrize(
    ("type", "sure", "shown"),
    [("whitehead", 0.6, "whitehead"), ("pustule", 0.9, "pustule"), ("pustule", 0.59, None),
     ("papule", 0.99, None)],
)  # fmt: skip
def test_the_type_shown_with_a_spot(type, sure, shown):
    assert sure_type(spot(type=type, sure=sure)) == shown
