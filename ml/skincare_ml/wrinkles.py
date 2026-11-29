"""Wrinkle marks -> amount of wrinkles -> level, and how well they agree with the expert masks.

The amount is the marked area as a percentage of YuNet's face box (so it does not depend on the photo
size). There is no "severe" level (decided 2026-11-29): severe means "no treatment, dermatologist"
in the rules engine, and wrinkles are not dangerous. FFHQ-Wrinkle has no grades: the limits are ours.
"""

import cv2
import numpy as np

from skincare_ml.segmentation_data import unet_crop_box
from skincare_ml.unet_data import SIZE, STORED_SIDE, place, placement, shrink

LEVELS = ("none", "mild", "moderate")
SHIFT = 3  # a line drawn up to 3 px beside the expert line counts as right (about 1% of the face)


def app_input(photo: np.ndarray, face) -> tuple[np.ndarray, float]:
    """What the app sends to the model for one photo (BGR): the U-Net face crop shrunk like the
    training data and put on a black 512 px square, and the face box's area in that square."""
    height, width = photo.shape[:2]
    left, top, right, bottom = unet_crop_box(face, width, height)
    crop = photo[top:bottom, left:right]
    crop, _ = shrink(crop, np.zeros_like(crop), STORED_SIDE)
    matrix = placement(crop.shape[1], crop.shape[0], SIZE)
    picture, _ = place(crop, np.zeros_like(crop), matrix, SIZE)
    scale = crop.shape[1] / (right - left) * float(np.hypot(matrix[0, 0], matrix[0, 1]))
    return picture, face.width * face.height * scale * scale


def clean_marks(probability: np.ndarray, cutoff: float, min_pixels: int) -> np.ndarray:
    """True where the model is sure enough, without specks smaller than min_pixels."""
    marks = (probability >= np.float32(cutoff)).astype(np.uint8)
    _, parts, stats, _ = cv2.connectedComponentsWithStats(marks, connectivity=8)
    keep = stats[:, cv2.CC_STAT_AREA] >= min_pixels
    keep[0] = False  # part 0 is the background
    return keep[parts]


def percent_of_face(marks: np.ndarray, face_area: float) -> float:
    return float(marks.sum()) / face_area * 100


def level(percent: float, mild_from: float, moderate_from: float) -> str:
    if percent >= moderate_from:
        return "moderate"
    return "mild" if percent >= mild_from else "none"


def _wider(marks: np.ndarray) -> np.ndarray:
    kernel = cv2.getStructuringElement(cv2.MORPH_ELLIPSE, (2 * SHIFT + 1, 2 * SHIFT + 1))
    return cv2.dilate(marks.astype(np.uint8), kernel) > 0


def count_photo(marks: np.ndarray, true: np.ndarray, face_area: float) -> dict:
    """Everything summarise() needs about one photo."""
    return {"overlap": int((marks & true).sum()), "marked": int(marks.sum()),
            "true": int(true.sum()), "marked_near_true": int((marks & _wider(true)).sum()),
            "true_near_marked": int((true & _wider(marks)).sum()),
            "percent": percent_of_face(marks, face_area),
            "true_percent": percent_of_face(true, face_area)}  # fmt: skip


def _ranks(values) -> np.ndarray:
    values = np.asarray(values, float)
    order = np.sort(values)
    return (np.searchsorted(order, values, "left") + np.searchsorted(order, values, "right")) / 2


def rank_correlation(a, b) -> float | None:
    """Spearman's correlation (ties share their rank)."""
    ra, rb = _ranks(a), _ranks(b)
    if ra.std() == 0 or rb.std() == 0:
        return None
    return float(np.corrcoef(ra, rb)[0, 1])


def _ratio(top, bottom) -> float | None:
    return round(float(top / bottom), 4) if bottom else None


def summarise(rows: list[dict], mild_from: float, moderate_from: float, seed: int = 0) -> dict:
    """Pixel scores, scores that accept a small shift, amount and level agreement. Ranges are 95%
    bootstrap ranges over photos."""

    def total(chosen, key):
        return sum(r[key] for r in chosen)

    def dice(chosen):
        return 2 * total(chosen, "overlap") / max(1, total(chosen, "marked") + total(chosen, "true"))

    def levels(key):
        return [LEVELS.index(level(r[key], mild_from, moderate_from)) for r in rows]

    ours, experts = levels("percent"), levels("true_percent")
    same = np.equal(ours, experts)
    rng = np.random.default_rng(seed)
    picks = [rng.integers(0, len(rows), len(rows)) for _ in range(1000)]
    dice_range = np.percentile([dice([rows[i] for i in pick]) for pick in picks], [2.5, 97.5])
    same_range = np.percentile([same[pick].mean() for pick in picks], [2.5, 97.5])
    table = np.zeros((3, 3), int)
    for expert, our in zip(experts, ours, strict=True):
        table[expert, our] += 1
    percent = np.array([r["percent"] for r in rows])
    true_percent = np.array([r["true_percent"] for r in rows])
    correlation = rank_correlation(percent, true_percent)
    return {
        "photos": len(rows),
        "dice": round(dice(rows), 4),
        "dice_95": [round(float(v), 3) for v in dice_range],
        "precision": _ratio(total(rows, "overlap"), total(rows, "marked")),
        "recall": _ratio(total(rows, "overlap"), total(rows, "true")),
        "precision_3px": _ratio(total(rows, "marked_near_true"), total(rows, "marked")),
        "recall_3px": _ratio(total(rows, "true_near_marked"), total(rows, "true")),
        "percent_median": round(float(np.median(percent)), 2),
        "true_percent_median": round(float(np.median(true_percent)), 2),
        "percent_bias": round(float((percent - true_percent).mean()), 3),
        "percent_rank_correlation": None if correlation is None else round(correlation, 3),
        "same_level": round(float(same.mean()), 3),
        "same_level_95": [round(float(v), 3) for v in same_range],
        "two_levels_off": int((np.abs(np.subtract(ours, experts)) > 1).sum()),
        "level_table_expert_rows_ours_columns": table.tolist(),
    }
