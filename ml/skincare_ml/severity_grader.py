"""The severity grader: the acne level from the WHOLE face, next to the pimple count (Phase 3 Step 7.4,
decided 2026-12-22).

Why: the app's level comes only from the pimple finder's count, so when a bad photo makes the finder
go quiet, the level drops with it (Step 7.1: 69% agreement with the dermatologists on clean faces,
34% on a typical bad selfie). Dermatologists grade the whole face at a glance; a second model that
does the same fails differently, so the two can be combined (the combination is chosen afterwards on
validation, on this laptop, from saved probabilities: it needs no GPU).

- Data: prepared/app_faces (skincare_ml/app_faces.py), the experts' grade of every ACNE04 training /
  validation photo, very severe counted as severe (the app's three levels, grading.app_level).
- Input: the server's face crop, face drawn 400-1,050 px and damaged at random (as the pimple finder's
  run D, skincare_ml/app_scale), mirrored half of the time, then resized to SIZE x SIZE.
- Network: EfficientNet (torchvision, ImageNet weights, BSD), last layer -> 3 level scores + 1 count.
- Loss (the idea of ACNE04's authors, Wu et al. 2019: grade and lesion count learned together, soft
  labels because neighbouring grades are close): cross-entropy on a SOFT target (most weight on the
  experts' level, some on its neighbours), each photo weighted by 1 / its level's frequency (severe
  is only ~12%), plus the dermatologists' lesion count (log scale) as a second target.
- Best epoch on VALIDATION: the mean of the agreement on clean faces and on damaged faces (fixed
  damage per photo, so every epoch is judged on the same pictures).
"""

import math
import random

import cv2
import numpy as np
import torch
import torchvision
from torch import nn

from skincare_ml.app_scale import DAMAGE_SHARE, draw_face_width, random_damage
from skincare_ml.grading import LEVELS, app_level
from skincare_ml.robustness import APP_FACE_WIDTH

IMAGENET_MEAN = np.array((0.485, 0.456, 0.406), dtype=np.float32)
IMAGENET_STD = np.array((0.229, 0.224, 0.225), dtype=np.float32)
ARCHITECTURES = {
    "b0": (torchvision.models.efficientnet_b0, torchvision.models.EfficientNet_B0_Weights.IMAGENET1K_V1),
    "b3": (torchvision.models.efficientnet_b3, torchvision.models.EfficientNet_B3_Weights.IMAGENET1K_V1),
}  # fmt: skip
SOFT_NEIGHBOUR = 0.15  # target weight on each neighbouring level (the rest on the experts' level)
COUNT_WEIGHT = 0.5  # weight of the lesion-count loss next to the level loss


def level_index(expert_grade: str) -> int:
    return LEVELS.index(app_level(expert_grade))


def soft_target(index: int, neighbour: float = SOFT_NEIGHBOUR) -> np.ndarray:
    target = np.zeros(len(LEVELS), dtype=np.float32)
    for other in (index - 1, index + 1):
        if 0 <= other < len(LEVELS):
            target[other] = neighbour
    target[index] = 1.0 - target.sum()
    return target


def grader_view(face: np.ndarray, face_width: float, size: int, rng: random.Random | None,
                damage: bool) -> np.ndarray:  # fmt: skip
    """The grader's input (RGB uint8, size x size). rng None = the clean app view (face shrunk to at
    most 1,000 px, no damage, no mirror); else a drawn face size, mirror and (if `damage`) damage
    on DAMAGE_SHARE of the views."""
    drawn = min(face_width, APP_FACE_WIDTH if rng is None else draw_face_width(rng))
    scale = drawn / face_width
    if scale < 1.0:
        face = cv2.resize(face, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    if rng is not None:
        if damage and rng.random() < DAMAGE_SHARE:
            face, _ = random_damage(face, drawn, rng)
        if rng.random() < 0.5:
            face = face[:, ::-1]
    interpolation = cv2.INTER_AREA if max(face.shape[:2]) > size else cv2.INTER_CUBIC
    return cv2.resize(np.ascontiguousarray(face), (size, size), interpolation=interpolation)


def to_tensor(view: np.ndarray) -> torch.Tensor:
    x = (view.astype(np.float32) / 255.0 - IMAGENET_MEAN) / IMAGENET_STD
    return torch.from_numpy(np.ascontiguousarray(x.transpose(2, 0, 1)))


class Grader(nn.Module):
    def __init__(self, architecture: str = "b0", pretrained: bool = True):
        super().__init__()
        make, weights = ARCHITECTURES[architecture]
        network = make(weights=weights if pretrained else None)
        features = network.classifier[1].in_features
        network.classifier[1] = nn.Linear(features, len(LEVELS) + 1)
        self.network = network

    def forward(self, x: torch.Tensor) -> tuple[torch.Tensor, torch.Tensor]:
        out = self.network(x)
        return out[:, : len(LEVELS)], out[:, len(LEVELS)]  # level scores, log(1 + count)


def class_weights(indexes: list[int]) -> np.ndarray:
    counts = np.bincount(indexes, minlength=len(LEVELS)).astype(float)
    return (counts.sum() / (len(LEVELS) * np.maximum(counts, 1))).astype(np.float32)


def loss_of(levels: torch.Tensor, counts: torch.Tensor, target: torch.Tensor, weight: torch.Tensor,
            true_count: torch.Tensor) -> torch.Tensor:  # fmt: skip
    """Weighted soft cross-entropy + COUNT_WEIGHT x smooth L1 on log(1 + lesion count)."""
    level_loss = -(target * torch.log_softmax(levels.float(), dim=1)).sum(dim=1)
    level_loss = (level_loss * weight).sum() / weight.sum()
    known = ~torch.isnan(true_count)
    count_loss = levels.new_zeros((), dtype=torch.float32)
    if known.any():
        count_loss = nn.functional.smooth_l1_loss(counts.float()[known], torch.log1p(true_count[known]))
    return level_loss + COUNT_WEIGHT * count_loss


def scores(levels: list[int], probabilities: np.ndarray) -> dict:
    """Agreement (the professor's accuracy), balanced accuracy and the table expert -> grader."""
    predicted = probabilities.argmax(axis=1)
    table = np.zeros((len(LEVELS), len(LEVELS)), dtype=int)
    for truth, guess in zip(levels, predicted, strict=True):
        table[truth, guess] += 1
    recall = [table[i, i] / table[i].sum() for i in range(len(LEVELS)) if table[i].sum()]
    return {"agreement": round(float(np.trace(table) / max(table.sum(), 1)), 4),
            "balanced_accuracy": round(float(np.mean(recall)) if recall else 0.0, 4),
            "expert_to_grader": {LEVELS[i]: dict(zip(LEVELS, map(int, table[i])))
                                 for i in range(len(LEVELS))}}  # fmt: skip


def cosine_lr(step: int, total: int, warmup: int, base: float) -> float:
    if step < warmup:
        return base * (step + 1) / warmup
    progress = (step - warmup) / max(1, total - warmup)
    return base * 0.5 * (1 + math.cos(math.pi * min(progress, 1.0)))
