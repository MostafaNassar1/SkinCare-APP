"""Is this photo good enough to scan? Every limit was measured on validation photos (never the
test): `python -m app.scripts.measure_photo_checks`, results in ml/DATASETS.md (Part 5.3).

Two steps: `decode` (the file) and `check` (the face in it). `check` collects every problem of the
photo, so the user can fix all of them in one retake.
"""

import io
import math
from dataclasses import dataclass, replace

import cv2
import numpy as np
from PIL import Image, ImageOps

from app.services.skin_ai.faces import Face

MAX_BYTES = 15 * 1024 * 1024
MAX_PIXELS = 50_000_000  # a 50 MP phone photo; checked before the pixels are unpacked into memory
FORMATS = ("JPEG", "PNG")  # JPEG includes the phones' kind with a second picture inside (MPO)

MIN_FACE = 700  # px wide; below it most pimples and nearly all severe acne are missed
DETAILED_FACE = 1000  # larger faces are shrunk to it, smaller ones get a note
MAX_YAW = 0.45  # nose tip to the middle of the eyes, in eye distances (0 = straight)
MAX_TILT = 20  # degrees; at 30 the wrinkle level of 4 in 10 faces changes
# YuNet knows upright faces: in an upside-down one it invents the eyes, so the tilt looks fine, but it
# is more sure of the photo turned back (321 validation faces and selfies: none wrongly refused)
MORE_SURE = 0.01
MAX_BLUR_FINE = 0.35  # face shown 600 px wide: light blur
MAX_BLUR_COARSE = 0.40  # face shown 256 px wide: stronger blur
MIN_LIGHT = 35  # mean grey of the face, 0-255 (low on purpose: it must be fair to dark skin)
MAX_WHITE = 0.15  # share of the face that is pure white (provisional, no real example yet)
WHITE = 245

MESSAGES = {
    "photo_too_large": "This photo is too large (at most 15 MB and 50 megapixels).",
    "unsupported_photo": "Please send a JPEG or PNG photo.",
    "unreadable_photo": "This photo could not be opened. Please take it again.",
    "no_face": "We could not see a face clearly. Hold still and look straight, in good light.",
    "several_faces": "Only your face should be in the photo.",
    "face_too_small": "Your face is too small in the photo. Move closer to the camera.",
    "face_turned": "Look straight at the camera and hold the phone upright.",
    "photo_blurry": "The photo is not sharp. Hold still, let the camera focus and take it again.",
    "photo_too_dark": "The photo is too dark. Face a window or a lamp.",
    "photo_too_bright": "The photo is too bright. Move away from the direct light.",
}


class PhotoRefused(Exception):
    """The photo cannot be scanned; `codes` are keys of MESSAGES, most important first."""

    def __init__(self, *codes: str) -> None:
        super().__init__(", ".join(codes))
        self.codes = list(codes)

    @property
    def problems(self) -> list[dict[str, str]]:
        return [{"code": code, "message": MESSAGES[code]} for code in self.codes]


@dataclass(frozen=True)
class Measures:
    face_width: float  # in the photo as sent
    yaw: float
    tilt: float  # degrees the head (or the phone) leans; 180 = upside down
    blur_fine: float
    blur_coarse: float
    light: float
    white: float


@dataclass(frozen=True)
class CheckedPhoto:
    photo: np.ndarray  # BGR, shrunk so that the face is at most DETAILED_FACE px wide
    face: Face  # in that photo
    measures: Measures
    low_detail: bool  # accepted, but a closer photo would show more: the app says so


def decode(data: bytes) -> np.ndarray:
    """The file as an upright BGR picture. Its content decides its type, never its name."""
    if len(data) > MAX_BYTES:
        raise PhotoRefused("photo_too_large")
    try:
        picture = Image.open(io.BytesIO(data), formats=FORMATS)
    except Image.DecompressionBombError as error:
        raise PhotoRefused("photo_too_large") from error
    except (OSError, SyntaxError, ValueError) as error:  # not one of FORMATS, or a broken header
        raise PhotoRefused("unsupported_photo") from error
    with picture:
        if picture.width * picture.height > MAX_PIXELS:
            raise PhotoRefused("photo_too_large")
        try:
            # phones store the photo sideways with a note "turn me" (EXIF orientation)
            rgb = np.asarray(ImageOps.exif_transpose(picture).convert("RGB"))
        except Exception as error:  # cut off or damaged
            raise PhotoRefused("unreadable_photo") from error
    return np.ascontiguousarray(rgb[..., ::-1])


def check(
    photo: np.ndarray, faces: list[Face], faces_turned: list[Face] | None = None
) -> CheckedPhoto:
    """`faces_turned`: the faces found in the same photo turned upside down."""
    if not faces:
        raise PhotoRefused("no_face")
    if len(faces) > 1:
        raise PhotoRefused("several_faces")
    measures = measure(photo, faces[0])
    if faces_turned and faces_turned[0].score > faces[0].score + MORE_SURE:
        measures = replace(measures, tilt=180.0)
    codes = problems_of(measures)
    if codes:
        raise PhotoRefused(*codes)
    small, face = shrink(photo, faces[0])
    return CheckedPhoto(small, face, measures, low_detail=measures.face_width < DETAILED_FACE)


def problems_of(m: Measures) -> list[str]:
    too_small = m.face_width < MIN_FACE
    # enlarging a small face looks like blur: "move closer" is the real advice then
    blurry = not too_small and (m.blur_fine > MAX_BLUR_FINE or m.blur_coarse > MAX_BLUR_COARSE)
    found = {
        "face_turned": m.yaw > MAX_YAW or m.tilt > MAX_TILT,
        "face_too_small": too_small,
        "photo_too_dark": m.light < MIN_LIGHT,
        "photo_too_bright": m.white > MAX_WHITE,
        "photo_blurry": blurry,
    }
    return [code for code, wrong in found.items() if wrong]


def measure(photo: np.ndarray, face: Face) -> Measures:
    coarse, fine = _face_grey(photo, face, 256), _face_grey(photo, face, 600)
    return Measures(
        face_width=face.width,
        yaw=_yaw(face),
        tilt=measure_tilt(face),
        blur_fine=_blur(fine),
        blur_coarse=_blur(coarse),
        light=float(coarse.mean()),
        white=float((coarse > WHITE).mean()),
    )


def shrink(photo: np.ndarray, face: Face) -> tuple[np.ndarray, Face]:
    """The same face size for every scan: standing closer must not look like more pimples."""
    scale = min(1.0, DETAILED_FACE / face.width)
    if scale == 1.0:
        return photo, face
    small = cv2.resize(photo, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    return small, Face(
        x=face.x * scale,
        y=face.y * scale,
        width=face.width * scale,
        height=face.height * scale,
        score=face.score,
        landmarks=tuple((x * scale, y * scale) for x, y in face.landmarks),
    )


def _yaw(face: Face) -> float:
    (right_x, right_y), (left_x, left_y), (nose_x, _) = face.landmarks[:3]
    eyes = float(np.hypot(left_x - right_x, left_y - right_y))
    return abs(nose_x - (right_x + left_x) / 2) / max(eyes, 1.0)


def measure_tilt(face: Face) -> float:
    """How far the line of the eyes is from horizontal, in degrees (180 = upside down)."""
    (right_x, right_y), (left_x, left_y) = face.landmarks[:2]
    return abs(math.degrees(math.atan2(left_y - right_y, left_x - right_x)))


def _face_grey(photo: np.ndarray, face: Face, width: int) -> np.ndarray:
    left, top = max(0, int(face.x)), max(0, int(face.y))
    crop = photo[top : int(face.y + face.height), left : int(face.x + face.width)]
    grey = cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
    scale = width / grey.shape[1]
    height = max(1, round(grey.shape[0] * scale))
    how = cv2.INTER_AREA if scale < 1 else cv2.INTER_LINEAR
    return cv2.resize(grey, (width, height), interpolation=how)


def _blur(grey: np.ndarray) -> float:
    """How much detail is left after blurring again: a sharp photo loses most of it (near 0), a
    blurry one has little to lose (near 1). Middle of the face only: hair and edges look sharp."""
    height, width = grey.shape
    middle = grey[int(0.1 * height) : int(0.9 * height), int(0.15 * width) : int(0.85 * width)]
    calm = cv2.GaussianBlur(middle.astype(np.float32), (0, 0), 1.0)  # camera noise is not detail
    again = cv2.GaussianBlur(calm, (0, 0), 2.5)

    def detail(picture: np.ndarray) -> float:
        return float(np.abs(cv2.Laplacian(picture, cv2.CV_32F)).mean())

    return detail(again) / (detail(calm) + 1e-6)
