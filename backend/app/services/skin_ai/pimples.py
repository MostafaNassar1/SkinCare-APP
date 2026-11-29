"""The pimple finder: overlapping full-resolution tiles of the face crop, one after the other, and the
same spot seen in two tiles counted once. Copied from ml/ (tiled_predict.py + Ultralytics' letterbox).
"""

import cv2
import numpy as np

PADDING = 114  # Ultralytics' grey


def tile_origins(length: int, tile: int, overlap: int) -> list[int]:
    """Start positions covering 0..length (the last tile ends exactly at the edge)."""
    if length <= tile:
        return [0]
    return [*range(0, length - tile, tile - overlap), length - tile]


def letterbox(image: np.ndarray, size: int) -> tuple[np.ndarray, float, int, int]:
    """The picture resized to fit a size x size square, centred on grey; scale and left/top pad."""
    height, width = image.shape[:2]
    scale = min(size / height, size / width)
    new_width, new_height = max(round(width * scale), 1), max(round(height * scale), 1)
    if (new_width, new_height) != (width, height):
        image = cv2.resize(image, (new_width, new_height), interpolation=cv2.INTER_LINEAR)
    left, top = round((size - new_width) / 2 - 0.1), round((size - new_height) / 2 - 0.1)
    canvas = np.full((size, size, 3), PADDING, np.uint8)
    canvas[top : top + new_height, left : left + new_width] = image
    return canvas, scale, left, top


def nms(boxes: np.ndarray, scores: np.ndarray, iou: float) -> np.ndarray:
    """Non-maximum suppression: indexes kept, most confident first."""
    x1, y1, x2, y2 = boxes.T
    areas = (x2 - x1) * (y2 - y1)
    order = np.argsort(-scores, kind="stable")
    kept = []
    while len(order):
        best, rest = order[0], order[1:]
        kept.append(best)
        width = np.minimum(x2[best], x2[rest]) - np.maximum(x1[best], x1[rest])
        height = np.minimum(y2[best], y2[rest]) - np.maximum(y1[best], y1[rest])
        overlap = np.clip(width, 0, None) * np.clip(height, 0, None)
        union = areas[best] + areas[rest] - overlap
        order = rest[overlap <= iou * union]
    return np.array(kept, dtype=int)


def find(session, crop: np.ndarray, settings: dict) -> tuple[np.ndarray, np.ndarray]:
    """Boxes (x1 y1 x2 y2 in the BGR crop's pixels) and confidences above the count cutoff, most
    confident first."""
    tile, height, width = settings["tile"], *crop.shape[:2]
    all_boxes, all_scores = [], []
    for y in tile_origins(height, tile, settings["overlap"]):
        for x in tile_origins(width, tile, settings["overlap"]):
            boxes, scores = _one_tile(session, crop[y : y + tile, x : x + tile], settings)
            all_boxes.append(boxes + np.array([x, y, x, y], np.float32))
            all_scores.append(scores)
    boxes, scores = np.concatenate(all_boxes), np.concatenate(all_scores)
    kept = nms(boxes, scores, settings["merge_iou"])[: settings["max_detections"]]
    return boxes[kept], scores[kept]


def _one_tile(session, picture: np.ndarray, settings: dict) -> tuple[np.ndarray, np.ndarray]:
    size = settings["tile"]
    canvas, scale, left, top = letterbox(picture, size)
    tensor = canvas[..., ::-1].transpose(2, 0, 1)[None].astype(np.float32) / 255
    output = session.run(None, {session.get_inputs()[0].name: tensor})[0][0]  # 5 x candidates
    found = output[:, output[4] > settings["count_cutoff"]]
    centre_x, centre_y, width, height, scores = found
    boxes = np.stack(
        [centre_x - width / 2, centre_y - height / 2, centre_x + width / 2, centre_y + height / 2],
        axis=1,
    )
    kept = nms(boxes, scores, settings["tile_nms_iou"])[: settings["max_detections"]]
    boxes = (boxes[kept] - np.array([left, top, left, top], np.float32)) / scale
    limits = np.array([picture.shape[1], picture.shape[0]] * 2, np.float32)
    return np.clip(boxes, 0, limits).astype(np.float32), scores[kept]


def grade(count: int, settings: dict) -> str:
    """The acne level of a count (limits learned on validation photos)."""
    if count <= settings["mild_up_to"]:
        return "mild"
    return "moderate" if count <= settings["moderate_up_to"] else "severe"
