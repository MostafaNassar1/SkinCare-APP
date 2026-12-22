"""App-scale face crops for the severity grader and the type model (Phase 3 Step 7.4/7.5)."""

import json

import cv2
import numpy as np
import pytest

from skincare_ml.app_faces import export_app_faces, load_faces, read_face, to_crop
from skincare_ml.app_scale import STORE_FACE_WIDTH
from skincare_ml.robustness import app_crop, crop_window


def write_photo(path, width, height, red_boxes=()):
    picture = np.full((height, width, 3), 128, np.uint8)
    for x1, y1, x2, y2 in red_boxes:
        picture[y1:y2, x1:x2] = (0, 0, 255)  # BGR red
    cv2.imwrite(str(path), picture)


def test_crop_window_is_the_window_app_crop_cuts():
    photo = np.zeros((3456, 3112, 3), np.uint8)
    face = (900.0, 1100.0, 1733.0, 1800.0)
    scale, (left, top, right, bottom) = crop_window(photo.shape, face)
    crop, _, width = app_crop(photo, np.zeros((0, 4)), face)
    assert crop.shape[:2] == (bottom - top, right - left)
    assert width == pytest.approx(1000) and scale == pytest.approx(1000 / 1733)


def test_to_crop_moves_a_box_into_the_crop_and_drops_outside_ones():
    meta = {"scale": 0.5, "window": [100, 200, 900, 1000]}
    assert to_crop([400, 600, 440, 640], meta) == [100.0, 100.0, 120.0, 120.0]
    assert to_crop([10, 10, 30, 30], meta) is None  # centre left of the window


def test_export_keeps_train_and_val_faces_and_their_type_labels(tmp_path):
    sources, out = tmp_path / "sources", tmp_path / "out"
    sources.mkdir()
    images, faces = [], {}
    for name, split in (("a", "train"), ("b", "val"), ("c", "test"), ("d", "train")):
        write_photo(sources / f"{name}.jpg", 3000, 3000, [(1500, 1500, 1540, 1540)])
        images.append({"file": f"{name}.jpg", "split": split, "expert_grade": "severe",
                       "original_lesion_count": 30})  # fmt: skip
        if name != "d":  # d: no face found
            faces[f"{name}.jpg"] = [800, 800, 1400, 1400]
    examples = [
        {"id": "a#1", "file": "a.jpg", "split": "train", "label": "pustule", "box": [1500, 1500, 1540, 1540]},
        {"id": "b#1", "file": "b.jpg", "split": "val", "label": "papule", "box": [1500, 1500, 1540, 1540]},
        {"id": "c#1", "file": "c.jpg", "split": "test", "label": "papule", "box": [1500, 1500, 1540, 1540]},
        {"id": "a#2", "file": "a.jpg", "split": "train", "label": "papule", "box": [10, 10, 40, 40]},
    ]  # fmt: skip
    counts = export_app_faces({"images": images}, faces, sources, out, examples)
    assert counts["train"] == {"faces": 1, "no_face": 1} and counts["val"]["faces"] == 1
    assert counts["type_items"] == {"train": 1, "val": 1, "outside_the_crop": 1}
    table = load_faces(out)
    assert set(table) == {"a", "b"}  # never the test photo
    assert table["a"]["face_width"] == pytest.approx(min(1400, STORE_FACE_WIDTH), abs=0.5)
    assert table["a"]["lesion_count"] == 30 and table["a"]["expert_grade"] == "severe"
    face = read_face(out, "a", table["a"])
    items = json.loads((out / "type_items.json").read_text(encoding="utf-8"))
    assert {i["id"] for i in items} == {"a#1", "b#1"}
    x1, y1, x2, y2 = (int(round(v)) for v in items[0]["box"])
    centre = face[(y1 + y2) // 2, (x1 + x2) // 2]
    assert centre[0] > 200 and centre[1] < 60  # the red spot is where the box says (RGB)
    with pytest.raises(FileExistsError):
        export_app_faces({"images": images}, faces, sources, out, examples)
