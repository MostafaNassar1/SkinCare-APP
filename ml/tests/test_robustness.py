"""Photo damage and the app-like scoring of the robustness benchmark (Phase 3 Step 7.1)."""

import random

import cv2
import numpy as np
import pytest

from skincare_ml import degradations as d
from skincare_ml.robustness import NO_ACNE, app_crop, app_severity, severity_table, summarise

SETTINGS = {"display_cutoff": 0.2, "count_cutoff": 0.13,
            "grade_limits": {"mild_up_to": 14, "moderate_up_to": 69}}  # fmt: skip


def skin(size=400, seed=1):
    """A textured test picture (sharp detail, so blur is measurable)."""
    rng = np.random.default_rng(seed)
    picture = np.full((size, size, 3), 170, np.uint8)
    for _ in range(80):
        x, y = rng.integers(10, size - 10, 2)
        cv2.circle(picture, (int(x), int(y)), int(rng.integers(2, 6)), (200, 90, 90), -1)
    return picture


def sharpness(picture):
    return float(cv2.Laplacian(cv2.cvtColor(picture, cv2.COLOR_RGB2GRAY), cv2.CV_64F).var())


@pytest.mark.parametrize("condition", d.CONDITIONS, ids=lambda c: c.name)
def test_every_damage_is_repeatable_and_keeps_the_picture_valid(condition):
    picture = skin()
    first, factor = d.apply(condition, picture, 300, "photo.jpg")
    again, factor_again = d.apply(condition, picture, 300, "photo.jpg")
    assert np.array_equal(first, again) and factor == factor_again
    assert first.dtype == np.uint8 and first.ndim == 3 and first.shape[2] == 3
    assert 0 < factor <= 1
    assert first.shape[:2] == tuple(round(s * factor) for s in picture.shape[:2])
    assert np.array_equal(picture, skin())  # the original is never changed


def test_clean_changes_nothing():
    picture = skin()
    out, factor = d.apply(d.CONDITIONS[0], picture, 300, "x")
    assert d.CONDITIONS[0].kind == "clean" and factor == 1.0 and np.array_equal(out, picture)


def test_stronger_blur_removes_more_detail():
    picture = skin()
    values = [sharpness(d.gaussian_blur(picture, 1000, s)) for s in (0.001, 0.002, 0.004)]
    assert sharpness(picture) > values[0] > values[1] > values[2]
    motion = [sharpness(d.motion_blur(picture, 1000, s, 30)) for s in (0.01, 0.04)]
    assert sharpness(picture) > motion[0] > motion[1]


def test_blur_is_relative_to_the_face_width():
    picture = skin()
    # 0.2% of a 1,000 px face = sigma 2 px
    assert np.array_equal(d.gaussian_blur(picture, 1000, 0.002),
                          cv2.GaussianBlur(picture, (0, 0), 2, borderType=cv2.BORDER_REFLECT))  # fmt: skip


def test_motion_kernel_is_a_line_that_keeps_the_brightness():
    kernel = d.motion_kernel(9, 0)
    assert kernel.sum() == pytest.approx(1.0, abs=1e-5)
    assert np.count_nonzero(kernel[kernel.shape[0] // 2]) == 9
    flat = np.full((50, 50, 3), 120, np.uint8)
    assert np.abs(d.motion_blur(flat, 1000, 0.02, 45).astype(int) - 120).max() <= 1


def test_low_resolution_shrinks_but_never_enlarges():
    picture = skin(400)
    small, factor = d.low_resolution(picture, 1000, 500)
    assert factor == 0.5 and small.shape[:2] == (200, 200)
    same, factor = d.low_resolution(picture, 300, 700)
    assert factor == 1.0 and np.array_equal(same, picture)


def test_brightness_and_noise_stay_in_range_and_never_change_the_hue_of_grey():
    grey = np.full((40, 40, 3), 128, np.uint8)
    assert d.brightness(grey, 0.5).max() == 64
    assert d.brightness(np.full((4, 4, 3), 250, np.uint8), 1.4).max() == 255
    noisy = d.sensor_noise(grey, 10, np.random.default_rng(0))
    assert abs(float(noisy.mean()) - 128) < 2 and noisy.std() > 5
    assert abs(float(noisy[:, :, 0].mean()) - float(noisy[:, :, 2].mean())) < 2


def test_typical_bad_selfie_varies_by_photo_but_not_by_run():
    picture = skin()
    a, _ = d.typical_bad_selfie(picture, 1000, random.Random("a"))
    b, _ = d.typical_bad_selfie(picture, 1000, random.Random("b"))
    a2, _ = d.typical_bad_selfie(picture, 1000, random.Random("a"))
    assert np.array_equal(a, a2) and (a.shape != b.shape or not np.array_equal(a, b))


def test_app_crop_shrinks_the_face_to_1000_px_and_moves_the_boxes():
    photo = np.zeros((4000, 4000, 3), np.uint8)
    face = (1000.0, 1000.0, 2000.0, 2000.0)  # x, y, width, height
    truth = np.array([[1500, 1500, 1540, 1540], [10, 10, 30, 30]], dtype=float)  # 2nd: outside
    crop, boxes, width = app_crop(photo, truth, face)
    assert width == 1000
    # shrunk by 2: face at 500..1500; margin 200 -> crop 300..1700 (1,400 px)
    assert crop.shape[:2] == (1400, 1400)
    assert boxes.tolist() == [[450.0, 450.0, 470.0, 470.0]]


def test_app_crop_never_enlarges_a_small_face_and_stays_inside_the_photo():
    photo = np.zeros((900, 800, 3), np.uint8)
    crop, boxes, width = app_crop(photo, np.zeros((0, 4)), (50.0, 100.0, 600.0, 700.0))
    # margins 120 / 140 px: cut at the left, top and bottom edges; right = 50 + 600 + 120
    assert width == 600 and crop.shape[:2] == (900, 770)
    assert boxes.shape == (0, 4)


def spots(n, side=10.0, score=0.5):
    boxes = np.array([[i * 20, 0, i * 20 + side, side] for i in range(n)], dtype=float)
    return boxes.reshape(-1, 4), np.full(n, score)


def test_app_severity_follows_the_app_rules():
    boxes, scores = spots(2)
    assert app_severity(boxes, scores, 1000, SETTINGS) == NO_ACNE  # fewer than 3 drawn
    boxes, scores = spots(3)
    assert app_severity(boxes, scores, 1000, SETTINGS) == "mild"
    boxes, scores = spots(15, score=0.15)  # counted, but none drawn
    assert app_severity(boxes, scores, 1000, SETTINGS) == NO_ACNE
    boxes, scores = spots(15)
    assert app_severity(boxes, scores, 1000, SETTINGS) == "moderate"  # 15 > 14
    boxes, scores = spots(70)
    assert app_severity(boxes, scores, 1000, SETTINGS) == "severe"
    boxes, scores = spots(3, side=140)  # wider than 13% of the face: an ear, not a pimple
    assert app_severity(boxes, scores, 1000, SETTINGS) == NO_ACNE


def test_severity_table_counts_no_acne_as_a_mistake():
    found, scores = spots(5)
    rows = [{"pred": found, "scores": scores, "face_width": 1000, "expert_grade": "mild"},
            {"pred": np.zeros((0, 4)), "scores": np.zeros(0), "face_width": 1000,
             "expert_grade": "very_severe"}]  # fmt: skip
    table = severity_table(rows, SETTINGS)
    assert table["agreement"] == 0.5 and table["acne_found"] == 0.5
    assert table["expert_to_app"]["severe"][NO_ACNE] == 1
    assert table["expert_to_app"]["mild"]["mild"] == 1


def test_summarise_scores_dots_on_the_pimples():
    truth = np.array([[0, 0, 10, 10], [100, 100, 110, 110], [200, 200, 210, 210]], dtype=float)
    pred = np.array([[1, 1, 9, 9], [101, 101, 109, 109], [500, 500, 510, 510]], dtype=float)
    rows = [{"pred": pred, "scores": np.array([0.5, 0.5, 0.5]), "truth": truth,
             "face_width": 1000, "expert_grade": "mild"}]  # fmt: skip
    result = summarise(rows, SETTINGS)
    assert result["dots_precision"] == pytest.approx(2 / 3, abs=1e-3)
    assert result["dots_recall"] == pytest.approx(2 / 3, abs=1e-3)
    assert result["severity_agreement"] == 1.0
