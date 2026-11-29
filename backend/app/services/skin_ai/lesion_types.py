"""Whitehead / papule / pustule from a close-up of each found spot (as in ml/type_model.py)."""

import numpy as np
from PIL import Image

BATCH = 32


def close_up_square(
    box, width: int, height: int, scale: float, minimum: int
) -> tuple[int, int, int, int]:
    """A square around the spot, `scale` times its size (at least `minimum` px), shifted inside the
    photo at the edges."""
    x1, y1, x2, y2 = (float(v) for v in box)
    side = min(max(int(max(x2 - x1, y2 - y1) * scale), minimum), width, height)
    centre_x, centre_y = (x1 + x2) / 2, (y1 + y2) / 2
    left = int(min(max(centre_x - side / 2, 0), width - side))
    top = int(min(max(centre_y - side / 2, 0), height - side))
    return left, top, left + side, top + side


def classify(session, photo: np.ndarray, boxes: np.ndarray, settings: dict) -> np.ndarray:
    """Probabilities (one row per box, columns in settings["classes"] order). `boxes` in pixels of
    the BGR photo."""
    height, width = photo.shape[:2]
    size = settings["size"]
    rows = [np.zeros((0, len(settings["classes"])), np.float32)]
    for start in range(0, len(boxes), BATCH):
        batch = []
        for box in boxes[start : start + BATCH]:
            left, top, right, bottom = close_up_square(
                box, width, height, settings["close_up_scale"], settings["close_up_min"]
            )
            rgb = np.ascontiguousarray(photo[top:bottom, left:right, ::-1])
            # Pillow, not OpenCV: the model was trained on Pillow's (smoother) shrinking
            small = Image.fromarray(rgb).resize((size, size), Image.Resampling.LANCZOS)
            batch.append(np.asarray(small, np.float32).transpose(2, 0, 1) / 255)
        rows.append(session.run(None, {session.get_inputs()[0].name: np.stack(batch)})[0])
    return np.concatenate(rows)
