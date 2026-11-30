"""One photo through every model. Loaded on the first scan (about a second) and kept in memory."""

import threading
import time
from dataclasses import dataclass, field
from functools import lru_cache

import cv2
import numpy as np

from app.core.config import get_settings
from app.services.skin_ai import faces, lesion_types, photo_checks, pimples, wrinkles
from app.services.skin_ai.faces import Face
from app.services.skin_ai.model_files import load_manifest, open_session


@dataclass(frozen=True)
class Spot:
    box: tuple[float, float, float, float]  # x1 y1 x2 y2 in photo pixels
    confidence: float
    shown: bool  # sure enough for a dot on the photo (the others only count for the level)
    type: str  # whitehead | papule | pustule
    type_confidence: float


@dataclass(frozen=True)
class Analysis:
    model_version: str
    face: Face
    spots: list[Spot]
    wrinkle_percent: float
    wrinkle_level: str | None
    wrinkle_confidence: float  # mean probability of the marked pixels
    wrinkle_marks: np.ndarray  # True = wrinkle, in the model's square
    wrinkle_placement: wrinkles.Placement
    seconds: dict[str, float] = field(default_factory=dict)


class Analyzer:
    def __init__(self, folder: str, threads: int):
        files = load_manifest(folder)
        self.version = files.version
        self.settings = files.settings
        self._face_model = files.paths["face"]
        self._sessions = {
            name: open_session(files.paths[name], threads)
            for name in ("pimples", "types", "wrinkles")
        }
        # one photo at a time: two at once would need twice the memory and take as long
        self._lock = threading.Lock()

    def find_faces(self, photo: np.ndarray) -> list[Face]:
        return faces.find_faces(photo, self._face_model, self.settings["face"])

    def check_photo(self, data: bytes) -> photo_checks.CheckedPhoto:
        """The uploaded file, opened and checked (PhotoRefused when it cannot be scanned)."""
        with self._lock:  # a large photo takes a lot of memory while it is open
            photo = photo_checks.decode(data)
            found = self.find_faces(photo)
            turned = self.find_faces(cv2.rotate(photo, cv2.ROTATE_180)) if found else []
            return photo_checks.check(photo, found, turned)

    def analyze(self, photo: np.ndarray, face: Face) -> Analysis:
        """`photo`, `face`: from `check_photo` (BGR, the face at most 1,000 px wide)."""
        with self._lock:
            return self._analyze(photo, face)

    def _analyze(self, photo: np.ndarray, face: Face) -> Analysis:
        seconds = {}
        began = time.perf_counter()

        def lap(name: str) -> None:
            nonlocal began
            now = time.perf_counter()
            seconds[name] = round(now - began, 2)
            began = now

        config = self.settings["pimples"]
        height, width = photo.shape[:2]
        margin = config["margin"]
        left, top, right, bottom = faces.crop_box(
            face, width, height, margin, margin, margin, margin
        )
        crop = photo[top:bottom, left:right]
        boxes, scores = pimples.find(self._sessions["pimples"], crop, config)
        boxes = boxes + np.array([left, top, left, top], np.float32)
        lap("pimples")

        types = self.settings["types"]
        probabilities = lesion_types.classify(self._sessions["types"], photo, boxes, types)
        lap("types")

        marks, percent, sure, placement = wrinkles.find(
            self._sessions["wrinkles"], photo, face, self.settings["wrinkles"]
        )
        lap("wrinkles")

        spots = [
            Spot(
                box=tuple(float(v) for v in box),
                confidence=float(score),
                shown=bool(score >= config["display_cutoff"]),
                type=types["classes"][int(row.argmax())],
                type_confidence=float(row.max()),
            )
            for box, score, row in zip(boxes, scores, probabilities, strict=True)
        ]
        return Analysis(
            model_version=self.version,
            face=face,
            spots=spots,
            wrinkle_percent=percent,
            wrinkle_level=wrinkles.level(percent, self.settings["wrinkles"]),
            wrinkle_confidence=sure,
            wrinkle_marks=marks,
            wrinkle_placement=placement,
            seconds=seconds,
        )


@lru_cache(maxsize=1)
def _load() -> Analyzer:
    settings = get_settings()
    return Analyzer(settings.scan_models_dir, settings.scan_threads)


_loading = threading.Lock()


def get_analyzer() -> Analyzer:
    """The one analyzer of this server; ModelsUnavailable when the files are missing or wrong."""
    # lru_cache alone lets two first scans at the same moment load the models twice (twice the
    # memory), each with its own "one photo at a time" lock
    with _loading:
        return _load()
