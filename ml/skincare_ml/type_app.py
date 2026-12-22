"""The lesion-type model trained on close-ups at the APP's scale with random damage (Phase 3 Step 7.5,
decided 2026-12-22).

The chosen type model (MobileNetV3-large, 96 px, 2026-11-04) learned from close-ups of the 3-5,000 px
originals, but the server cuts its close-ups from the face shrunk to at most 1,000 px (and phones /
screenshots give smaller, blurrier faces). Here, each time a labelled pimple is shown:
- the face is drawn at an app-like size (skincare_ml/app_scale.draw_face_width, 400-1,050 px),
- the neighbourhood is shrunk to it and, on DAMAGE_SHARE of the views, damaged
  (app_scale.random_damage: out of focus, shaking, noise / low light, exposure, JPEG),
- the close-up is then cut exactly as on the server (circle x3, at least 64 px, Pillow LANCZOS to
  96 px; skincare_ml/type_model.close_up), plus flips and small rotations (type_model).
Colours are never changed (redness and a white / yellow centre separate the types).
Selection on VALIDATION: the mean balanced accuracy on clean app-scale close-ups and on damaged ones
(fixed damage per close-up). The current model is scored on the same close-ups for comparison.
"""

import math
import random

import cv2
import numpy as np
import torch
from PIL import Image

from skincare_ml.app_scale import DAMAGE_SHARE, SMALLEST_FACE, draw_face_width, random_damage
from skincare_ml.lesion_types import LEARNED, crop_square
from skincare_ml.robustness import APP_FACE_WIDTH
from skincare_ml.type_model import CLOSE_UP, EVAL_TRANSFORM, SIZE, close_up

CONTEXT = 1.25  # the stored neighbourhood: 25% more than the largest close-up ever cut from it


def neighbourhood(face: np.ndarray, box, face_width: float) -> tuple[np.ndarray, list[float]]:
    """(the part of the face crop any close-up of this pimple can come from, the box in it).
    The largest close-up is at the smallest drawn face: max(3 x circle, 64 / shrink) crop px."""
    smallest = min(1.0, SMALLEST_FACE / face_width)
    side = max(max(box[2] - box[0], box[3] - box[1]) * CLOSE_UP[0], CLOSE_UP[1] / smallest) * CONTEXT
    height, width = face.shape[:2]
    left, top, right, bottom = crop_square(tuple(box), width, height, 0.0, math.ceil(side))
    moved = [box[0] - left, box[1] - top, box[2] - left, box[3] - top]
    return face[top:bottom, left:right].copy(), moved


def type_view(patch: np.ndarray, box, face_width: float, rng: random.Random | None,
              damage: bool, size: int = SIZE) -> Image.Image:  # fmt: skip
    """The close-up the type model sees. rng None = the clean app view (face at most 1,000 px)."""
    drawn = min(face_width, APP_FACE_WIDTH if rng is None else draw_face_width(rng))
    scale = drawn / face_width
    if scale < 1.0:
        patch = cv2.resize(patch, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        box = [v * scale for v in box]
    if rng is not None and damage and rng.random() < DAMAGE_SHARE:
        patch, _ = random_damage(patch, drawn, rng)
    return close_up(Image.fromarray(np.ascontiguousarray(patch)), box, size)


@torch.no_grad()
def predict(model, images: list[Image.Image], device, batch_size: int = 256) -> np.ndarray:
    """Probabilities (one row per image, columns in LEARNED order)."""
    model.eval()
    rows = []
    for start in range(0, len(images), batch_size):
        x = torch.stack([EVAL_TRANSFORM(image) for image in images[start : start + batch_size]])
        rows.append(torch.softmax(model(x.to(device)).float(), dim=1).cpu().numpy())
    return np.concatenate(rows) if rows else np.zeros((0, len(LEARNED)))
