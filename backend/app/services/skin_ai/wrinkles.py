"""Wrinkle lines and their amount (as in ml/wrinkles.py): face crop -> 512 px square -> probability
of a wrinkle per pixel -> marked area as % of the face box -> level (no "severe" level)."""

from dataclasses import dataclass

import cv2
import numpy as np

from app.services.skin_ai.faces import Face, crop_box


@dataclass(frozen=True)
class Placement:
    """Where the model's square lies in the photo."""

    left: int  # the crop's corner in the photo
    top: int
    matrix: np.ndarray  # crop (after shrinking) -> square
    shrink: float  # photo pixels -> shrunk crop pixels
    face_area: float  # of the face box, in square pixels


def model_input(photo: np.ndarray, face: Face, settings: dict) -> tuple[np.ndarray, Placement]:
    height, width = photo.shape[:2]
    left, top, right, bottom = crop_box(face, width, height, **settings["margins"])
    crop = photo[top:bottom, left:right]
    scale = min(1.0, settings["crop_longest_side"] / max(crop.shape[:2]))
    if scale < 1.0:
        new_size = (max(1, round(crop.shape[1] * scale)), max(1, round(crop.shape[0] * scale)))
        crop = cv2.resize(crop, new_size, interpolation=cv2.INTER_AREA)
    size = settings["input_size"]
    crop_height, crop_width = crop.shape[:2]
    zoom = size / max(crop_width, crop_height)
    matrix = cv2.getRotationMatrix2D((crop_width / 2, crop_height / 2), 0, zoom)
    matrix[0, 2] += size / 2 - crop_width / 2
    matrix[1, 2] += size / 2 - crop_height / 2
    square = cv2.warpAffine(
        crop, matrix, (size, size), flags=cv2.INTER_LINEAR,
        borderMode=cv2.BORDER_CONSTANT, borderValue=(0, 0, 0),
    )  # fmt: skip
    shrink = crop_width / (right - left)
    total = shrink * float(np.hypot(matrix[0, 0], matrix[0, 1]))
    area = face.width * face.height * total * total
    return square, Placement(left, top, matrix, shrink, area)


def clean_marks(probability: np.ndarray, cutoff: float, min_pixels: int) -> np.ndarray:
    """True where the model is sure enough, without specks."""
    marks = (probability >= np.float32(cutoff)).astype(np.uint8)
    _, parts, stats, _ = cv2.connectedComponentsWithStats(marks, connectivity=8)
    keep = stats[:, cv2.CC_STAT_AREA] >= min_pixels
    keep[0] = False  # part 0 is the background
    return keep[parts]


def find(session, photo: np.ndarray, face: Face, settings: dict):
    """(marks in the model's square, their % of the face box, the mean probability of the marked
    pixels (0 without marks), where the square lies)."""
    square, placement = model_input(photo, face, settings)
    tensor = square[..., ::-1].transpose(2, 0, 1)[None].astype(np.float32) / 255
    probability = session.run(None, {session.get_inputs()[0].name: tensor})[0][0, 0]
    marks = clean_marks(probability, settings["cutoff"], settings["min_pixels"])
    sure = float(probability[marks].mean()) if marks.any() else 0.0
    return marks, float(marks.sum()) / placement.face_area * 100, sure, placement


def level(percent: float, settings: dict) -> str | None:
    """None = no wrinkle concern."""
    if percent >= settings["moderate_from_percent"]:
        return "moderate"
    return "mild" if percent >= settings["mild_from_percent"] else None
