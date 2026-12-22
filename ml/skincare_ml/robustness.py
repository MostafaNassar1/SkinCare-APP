"""The robustness benchmark: the pimple finder scored as the APP runs it, on clean and damaged
validation faces (Phase 3 Step 7.1, decided 2026-12-22).

As the server (backend/app/services/skin_ai): the photo is shrunk so the face is at most 1,000 px
wide (OpenCV area resizing), the face is cropped with a 20% margin, the finder runs on 1,024 px
tiles of the crop. Only then is the damage applied (skincare_ml/degradations.py), so its strength
is the same on every face. Scores, all from the settings frozen in Step 3:
- dots: precision / recall of the drawn dots (display cutoff, "dot on the pimple" rule);
- found at the count cutoff (what the severity is computed from), AP50 with the box rule;
- severity as the app shows it: no acne below 3 drawn dots (every ACNE04 face has acne, so that is
  a mistake), else the level from the count of spots not wider than 13% of the face; compared with
  the dermatologists' grade (very severe = severe), the professor's "accuracy".
"""

import random

import cv2
import numpy as np

from skincare_ml.detection_metrics import score
from skincare_ml.grading import LEVELS, app_level, grade_from_count

APP_FACE_WIDTH = 1000  # backend photo_checks.DETAILED_FACE
MARGIN = 0.2  # server_models/models.json pimples.margin
MAX_SPOT_SIZE = 0.13  # backend scan_rules.MAX_SPOT_SIZE (of the face width)
MIN_ACNE_SPOTS = 3  # backend scan_rules.MIN_ACNE_SPOTS
NO_ACNE = "no acne"


def crop_window(photo_shape: tuple[int, ...], face_box: tuple[float, float, float, float],
                max_face_width: float = APP_FACE_WIDTH) -> tuple[float, tuple[int, int, int, int]]:  # fmt: skip
    """(scale, (left, top, right, bottom)) of the server's face crop: the photo is shrunk by `scale`
    (never enlarged) so the face is at most `max_face_width` px wide, then the face box + MARGIN is
    cut out, inside the shrunk photo (`photo_shape` = the ORIGINAL photo's shape)."""
    x, y, width, height = face_box
    scale = min(1.0, max_face_width / width)
    rows, cols = photo_shape[:2]
    if scale < 1.0:  # cv2.resize's rounding of the new size
        rows, cols = int(round(rows * scale)), int(round(cols * scale))
    x, y, width, height = (v * scale for v in face_box)
    left = max(0, int(x - width * MARGIN))
    top = max(0, int(y - height * MARGIN))
    right = min(cols, int(round(x + width * (1 + MARGIN))))
    bottom = min(rows, int(round(y + height * (1 + MARGIN))))
    return scale, (left, top, right, bottom)


def app_crop(photo: np.ndarray, truth: np.ndarray, face_box: tuple[float, float, float, float],
             max_face_width: float = APP_FACE_WIDTH) -> tuple[np.ndarray, np.ndarray, float]:  # fmt: skip
    """(face crop, expert boxes in its pixels, face width in its pixels) as the server prepares a
    photo. `face_box` = YuNet's x, y, width, height in the ORIGINAL photo; `truth` = expert boxes
    (x1 y1 x2 y2, original pixels); boxes whose centre is outside the crop are dropped. The face is
    shrunk to at most `max_face_width` (the server's 1,000 px; run D stores training faces a bit
    larger and shrinks them at random while training)."""
    scale, (left, top, right, bottom) = crop_window(photo.shape, face_box, max_face_width)
    if scale < 1.0:
        photo = cv2.resize(photo, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    truth = truth.reshape(-1, 4) * scale
    cx, cy = (truth[:, 0] + truth[:, 2]) / 2, (truth[:, 1] + truth[:, 3]) / 2
    inside = (cx >= left) & (cx < right) & (cy >= top) & (cy < bottom)
    moved = truth[inside] - np.array([left, top, left, top], dtype=float)
    moved = np.clip(moved, 0, [right - left, bottom - top] * 2)
    return photo[top:bottom, left:right].copy(), moved.reshape(-1, 4), face_box[2] * scale


def app_severity(boxes: np.ndarray, scores: np.ndarray, face_width: float, settings: dict) -> str:
    """The acne level the app would show (backend scan_rules.find_concerns)."""
    boxes = boxes.reshape(-1, 4)
    sides = np.maximum(boxes[:, 2] - boxes[:, 0], boxes[:, 3] - boxes[:, 1])
    real = (sides <= MAX_SPOT_SIZE * face_width) & (scores >= settings["count_cutoff"])
    drawn = real & (scores >= settings["display_cutoff"])
    if int(drawn.sum()) < MIN_ACNE_SPOTS:
        return NO_ACNE
    limits = (settings["grade_limits"]["mild_up_to"], settings["grade_limits"]["moderate_up_to"])
    return grade_from_count(int(real.sum()), limits)


def severity_table(rows: list[dict], settings: dict) -> dict:
    """Agreement with the dermatologists and the table expert -> app (with a "no acne" column)."""
    table = {e: {o: 0 for o in (NO_ACNE, *LEVELS)} for e in LEVELS}
    right = 0
    for row in rows:
        expert = app_level(row["expert_grade"])
        ours = app_severity(row["pred"], row["scores"], row["face_width"], settings)
        table[expert][ours] += 1
        right += expert == ours
    missed = sum(t[NO_ACNE] for t in table.values())
    return {"agreement": round(right / max(len(rows), 1), 4), "expert_to_app": table,
            "acne_found": round(1 - missed / max(len(rows), 1), 4)}  # fmt: skip


def summarise(rows: list[dict], settings: dict) -> dict:
    """Every score of one model under one condition."""
    dots = score(rows, cutoff=settings["display_cutoff"], rule="centre")
    counted = score(rows, cutoff=settings["count_cutoff"], rule="centre")
    boxes = score(rows, rule="box")
    severity = severity_table(rows, settings)
    return {
        "photos": len(rows),
        "severity_agreement": severity["agreement"],
        "acne_found": severity["acne_found"],
        "dots_precision": dots["precision"],
        "dots_recall": dots["recall"],
        "dots_recall_by_size": {k: v["recall"] for k, v in dots["recall_by_size"].items()},
        "count_recall": counted["recall"],
        "count_mean_bias": counted["count_mean_bias"],
        "AP50_box": boxes["AP50"],
        "severity": severity["expert_to_app"],
    }


RANGED = ("severity_agreement", "dots_precision", "dots_recall")


def ranges(rows: list[dict], settings: dict, rounds: int = 1000, seed: int = 2026) -> dict:
    """95% ranges of the main scores: the photos drawn again with replacement `rounds` times."""
    if rounds <= 0 or not rows:
        return {}
    rng = random.Random(seed)
    drawn = {key: [] for key in RANGED}
    for _ in range(rounds):
        sample = [rows[rng.randrange(len(rows))] for _ in rows]
        severity = severity_table(sample, settings)["agreement"]
        dots = score(sample, cutoff=settings["display_cutoff"], rule="centre")
        drawn["severity_agreement"].append(severity)
        drawn["dots_precision"].append(dots["precision"])
        drawn["dots_recall"].append(dots["recall"])
    return {key: [round(float(np.percentile(v, 2.5)), 4), round(float(np.percentile(v, 97.5)), 4)]
            for key, v in drawn.items()}  # fmt: skip
