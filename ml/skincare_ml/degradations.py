"""Photo damage: what real phone photos do to a face (Phase 3 Step 7, decided 2026-12-22).

The professor asked that pimples be found "blurry or not, however the camera is". Before training
anything, the pimple finder is scored on the same validation faces damaged in fixed, repeatable
ways (scripts/robustness_benchmark.py); the same functions are reused for training in Step 7.2.

Every strength is RELATIVE TO THE FACE WIDTH (blur of 0.2% of the face = 2 px on the app's 1,000 px
face), so a damage means the same on a big and a small face. Functions take and return RGB uint8
arrays; only `low_resolution` changes the size, and it returns the factor by which boxes must be
scaled. Hue is never changed (the redness of a spot is information).
"""

import random
from dataclasses import dataclass

import cv2
import numpy as np


def gaussian_blur(image: np.ndarray, face_width: float, share: float) -> np.ndarray:
    """Out of focus: Gaussian blur with sigma = `share` of the face width (Step 5.3 used the same
    measure: 0.3% made every acne face refused by the photo check)."""
    sigma = share * face_width
    if sigma <= 0:
        return image.copy()
    return cv2.GaussianBlur(image, (0, 0), sigmaX=sigma, borderType=cv2.BORDER_REFLECT)


def motion_kernel(length: int, angle_degrees: float) -> np.ndarray:
    """A straight line of `length` pixels at `angle_degrees`, summing to 1 (a shaking hand)."""
    length = max(1, int(round(length)))
    size = length if length % 2 else length + 1
    kernel = np.zeros((size, size), np.float32)
    kernel[size // 2, (size - length) // 2 : (size - length) // 2 + length] = 1.0
    turn = cv2.getRotationMatrix2D((size / 2 - 0.5, size / 2 - 0.5), angle_degrees, 1.0)
    kernel = cv2.warpAffine(kernel, turn, (size, size), flags=cv2.INTER_LINEAR)
    return kernel / max(float(kernel.sum()), 1e-6)


def motion_blur(image: np.ndarray, face_width: float, share: float,
                angle_degrees: float) -> np.ndarray:  # fmt: skip
    """Movement blur over `share` of the face width (Step 5.3: 2% found only 18% of the pimples)."""
    length = share * face_width
    if length < 2:
        return image.copy()
    kernel = motion_kernel(int(round(length)), angle_degrees)
    return cv2.filter2D(image, -1, kernel, borderType=cv2.BORDER_REFLECT)


def low_resolution(image: np.ndarray, face_width: float,
                   target_face_width: float) -> tuple[np.ndarray, float]:  # fmt: skip
    """The face shrunk to `target_face_width` px (far away, cheap camera). Never enlarged; the app
    keeps small faces at their size, so the boxes shrink by the returned factor."""
    factor = min(1.0, target_face_width / face_width)
    if factor >= 1.0:
        return image.copy(), 1.0
    height, width = image.shape[:2]
    size = (max(1, round(width * factor)), max(1, round(height * factor)))
    return cv2.resize(image, size, interpolation=cv2.INTER_AREA), factor


def jpeg(image: np.ndarray, quality: int) -> np.ndarray:
    """JPEG recompression (WhatsApp, social media)."""
    ok, data = cv2.imencode(".jpg", image[:, :, ::-1], [cv2.IMWRITE_JPEG_QUALITY, int(quality)])
    if not ok:
        raise ValueError("JPEG encoding failed")
    return cv2.imdecode(data, cv2.IMREAD_COLOR)[:, :, ::-1].copy()


def brightness(image: np.ndarray, factor: float) -> np.ndarray:
    """Darker (< 1) or brighter (> 1) exposure; bright areas clip at white like a real camera."""
    return np.clip(image.astype(np.float32) * factor, 0, 255).astype(np.uint8)


def sensor_noise(image: np.ndarray, sigma: float, rng: np.random.Generator) -> np.ndarray:
    """Low-light camera noise: grain in brightness plus weaker colour speckles (0-255 scale)."""
    height, width = image.shape[:2]
    grain = rng.normal(0.0, sigma, (height, width, 1))
    colour = rng.normal(0.0, sigma * 0.5, (height, width, 3))
    return np.clip(image.astype(np.float32) + grain + colour, 0, 255).astype(np.uint8)


def low_light(image: np.ndarray, sigma: float, rng: np.random.Generator) -> np.ndarray:
    """An evening selfie: underexposed, then brightened by the phone, which amplifies the noise."""
    dark = brightness(image, 0.55)
    return brightness(sensor_noise(dark, sigma * 0.55, rng), 1 / 0.55)


def beauty_smoothing(image: np.ndarray, face_width: float, strength: float) -> np.ndarray:
    """A phone's "beauty mode": edge-preserving smoothing that flattens skin texture. `strength`
    1 = light, 2 = strong (two passes)."""
    diameter = max(3, int(round(0.012 * face_width)) | 1)
    out = image
    for _ in range(max(1, int(round(strength)))):
        out = cv2.bilateralFilter(out, diameter, sigmaColor=25 * strength, sigmaSpace=diameter)
    return out


def screenshot(image: np.ndarray) -> np.ndarray:
    """A photo shown on a screen and captured: shrunk to half, enlarged back by the viewer,
    sharpened by the phone, then saved again as JPEG."""
    height, width = image.shape[:2]
    small = cv2.resize(image, (max(1, width // 2), max(1, height // 2)),
                       interpolation=cv2.INTER_AREA)  # fmt: skip
    back = cv2.resize(small, (width, height), interpolation=cv2.INTER_CUBIC)
    soft = cv2.GaussianBlur(back, (0, 0), 1.5)
    sharpened = cv2.addWeighted(back, 1.6, soft, -0.6, 0)
    return jpeg(sharpened, 70)


def typical_bad_selfie(image: np.ndarray, face_width: float,
                       rng: random.Random) -> tuple[np.ndarray, float]:  # fmt: skip
    """Several everyday problems at once, drawn at random (fixed by `rng`): a soft lens, sometimes a
    shake, a smaller face, noise, exposure and JPEG. Returns the picture and the box factor."""
    out = gaussian_blur(image, face_width, rng.uniform(0.0, 0.0015))
    if rng.random() < 0.4:
        out = motion_blur(out, face_width, rng.uniform(0.005, 0.015), rng.uniform(0, 180))
    out, factor = low_resolution(out, face_width, rng.uniform(600, 950))
    noise = np.random.default_rng(rng.randrange(2**32))
    out = sensor_noise(out, rng.uniform(0.0, 7.0), noise)
    out = brightness(out, rng.uniform(0.7, 1.2))
    return jpeg(out, rng.randint(40, 80)), factor


@dataclass(frozen=True)
class Condition:
    name: str  # e.g. "blur 0.2%"
    group: str  # e.g. "out of focus": rows of one curve in the report
    kind: str
    value: float = 0.0


# The benchmark (decided with the student 2026-12-22): each damage at 1-4 strengths
CONDITIONS = (
    Condition("clean", "clean", "clean"),
    *(Condition(f"out of focus {v:g}%", "out of focus", "gaussian", v / 100)
      for v in (0.1, 0.2, 0.3, 0.4)),
    *(Condition(f"shaking {v:g}%", "shaking", "motion", v / 100) for v in (1, 2, 4)),
    *(Condition(f"small face {v} px", "small face", "low_resolution", v) for v in (700, 500, 350)),
    *(Condition(f"JPEG {v}", "JPEG", "jpeg", v) for v in (50, 25)),
    *(Condition(f"low light {v}", "low light", "low_light", v) for v in (8, 16)),
    Condition("darker", "exposure", "brightness", 0.6),
    Condition("brighter", "exposure", "brightness", 1.4),
    *(Condition(f"beauty mode {v}", "beauty mode", "beauty", v) for v in (1, 2)),
    Condition("screenshot", "screenshot", "screenshot"),
    Condition("typical bad selfie", "typical bad selfie", "typical"),
)  # fmt: skip


def apply(condition: Condition, image: np.ndarray, face_width: float,
          seed: str) -> tuple[np.ndarray, float]:  # fmt: skip
    """The damaged picture and the factor for its boxes. `seed` (e.g. the photo's file name) makes
    every random choice repeatable, so every model sees exactly the same damaged faces."""
    rng = random.Random(f"{condition.name}:{seed}")
    kind, value = condition.kind, condition.value
    if kind == "clean":
        return image.copy(), 1.0
    if kind == "gaussian":
        return gaussian_blur(image, face_width, value), 1.0
    if kind == "motion":
        return motion_blur(image, face_width, value, rng.uniform(0, 180)), 1.0
    if kind == "low_resolution":
        return low_resolution(image, face_width, value)
    if kind == "jpeg":
        return jpeg(image, int(value)), 1.0
    if kind == "low_light":
        return low_light(image, value, np.random.default_rng(rng.randrange(2**32))), 1.0
    if kind == "brightness":
        return brightness(image, value), 1.0
    if kind == "beauty":
        return beauty_smoothing(image, face_width, value), 1.0
    if kind == "screenshot":
        return screenshot(image), 1.0
    if kind == "typical":
        return typical_bad_selfie(image, face_width, rng)
    raise ValueError(f"unknown damage: {kind}")
