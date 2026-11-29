"""Finding the face (YuNet, MIT licence). It only finds faces on a copy of about 640 px; the box is
scaled back to the original photo, from which the crops are taken (small spots need the detail)."""

from dataclasses import dataclass
from pathlib import Path

import cv2
import numpy as np


@dataclass(frozen=True)
class Face:
    x: float  # box in pixels of the original photo
    y: float
    width: float
    height: float
    score: float
    # eyes, nose tip, mouth corners (x, y) in pixels of the original photo
    landmarks: tuple[tuple[float, float], ...] = ()


def find_faces(image: np.ndarray, model: Path, settings: dict) -> list[Face]:
    """Every face of a BGR photo, best score first."""
    height, width = image.shape[:2]
    scale = min(1.0, settings["detection_max_side"] / max(width, height))
    small = image
    if scale < 1.0:
        small = cv2.resize(image, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    detector = cv2.FaceDetectorYN.create(
        str(model), "", (small.shape[1], small.shape[0]), settings["min_score"]
    )
    _, found = detector.detect(small)
    if found is None:
        return []
    faces = [
        Face(
            x=float(row[0]) / scale,
            y=float(row[1]) / scale,
            width=float(row[2]) / scale,
            height=float(row[3]) / scale,
            score=float(row[-1]),
            landmarks=tuple(
                (float(row[i]) / scale, float(row[i + 1]) / scale) for i in range(4, 14, 2)
            ),
        )
        for row in found
    ]
    return sorted(faces, key=lambda face: face.score, reverse=True)


def crop_box(
    face: Face, width: int, height: int, left: float, top: float, right: float, bottom: float
) -> tuple[int, int, int, int]:
    """(left, top, right, bottom) around the face with margins (shares of the face box), kept
    inside the photo."""
    return (
        max(0, int(face.x - left * face.width)),
        max(0, int(face.y - top * face.height)),
        min(width, int(round(face.x + face.width + right * face.width))),
        min(height, int(round(face.y + face.height + bottom * face.height))),
    )
