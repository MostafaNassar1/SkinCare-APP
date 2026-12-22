r"""Face crops at the app's scale for the severity grader and the type model (Phase 3 Step 7.4/7.5,
decided 2026-12-22).

Both models must learn from what the SERVER sees: the face cropped by YuNet (+20%) with the face at
most 1,000 px wide (skincare_ml/robustness.crop_window), not the 3-5,000 px originals. So every
TRAINING and VALIDATION photo with a face is saved once, as the server would crop it but with the
face up to STORE_FACE_WIDTH (1,100) px, so training can shrink it at random (skincare_ml/app_scale
draws 400-1,050 px). Test photos are never exported (frozen).

`scripts/build_app_faces.py` writes C:\SkinCareData\prepared\app_faces\:
- images/<split>/<stem>.jpg (BGR JPEG quality 95);
- faces.json: stem -> file, split, expert grade, the dermatologists' lesion count, face width (crop
  px), scale and crop window (to map original pixels into the crop);
- type_items.json: every learnable lesion-type label of the TRAIN and VAL photos (as
  lesion_types.labelled_examples: the frozen test labels are not included), its box in crop pixels.
The GPU laptop needs only this folder (no original photos) for the grader and the type model.
"""

import json
from pathlib import Path

import cv2
import numpy as np

from skincare_ml.app_scale import STORE_FACE_WIDTH
from skincare_ml.robustness import crop_window

FACES_FILE = "faces.json"
TYPE_ITEMS_FILE = "type_items.json"
SPLITS = ("train", "val")


def to_crop(box, meta: dict) -> list[float] | None:
    """An original-pixel box (x1 y1 x2 y2) in the crop's pixels; None when its centre is outside."""
    scale, (left, top, right, bottom) = meta["scale"], meta["window"]
    x1, y1, x2, y2 = (v * scale for v in box)
    cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
    if not (left <= cx < right and top <= cy < bottom):
        return None
    width, height = right - left, bottom - top
    moved = [x1 - left, y1 - top, x2 - left, y2 - top]
    return [round(float(min(max(v, 0), width if i % 2 == 0 else height)), 2)
            for i, v in enumerate(moved)]  # fmt: skip


def export_app_faces(manifest: dict, faces: dict, sources: Path, out: Path,
                     type_examples: list[dict]) -> dict:  # fmt: skip
    """Write the app_faces folder; returns counts. Refuses to write into an existing one.
    `faces`: file -> YuNet box (x, y, width, height); `type_examples`: lesion_types.labelled_examples
    (only train / val items are kept, whatever is passed)."""
    if out.exists():
        raise FileExistsError(f"{out} already exists; delete it to export again")
    counts = {split: {"faces": 0, "no_face": 0} for split in SPLITS}
    table = {}
    for image in manifest["images"]:
        split = image["split"]
        if split not in SPLITS:
            continue  # test photos stay frozen
        if image["file"] not in faces:
            counts[split]["no_face"] += 1
            continue
        picture = cv2.imread(str(sources / image["file"]))
        if picture is None:
            raise FileNotFoundError(sources / image["file"])
        box = faces[image["file"]]
        scale, window = crop_window(picture.shape, box, STORE_FACE_WIDTH)
        if scale < 1.0:
            picture = cv2.resize(picture, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
        left, top, right, bottom = window
        stem = Path(image["file"]).stem
        target = out / "images" / split / f"{stem}.jpg"
        target.parent.mkdir(parents=True, exist_ok=True)
        cv2.imwrite(str(target), picture[top:bottom, left:right], [cv2.IMWRITE_JPEG_QUALITY, 95])
        table[stem] = {"file": image["file"], "split": split, "expert_grade": image["expert_grade"],
                       "lesion_count": image.get("original_lesion_count"),
                       "face_width": round(float(box[2] * scale), 2), "scale": scale,
                       "window": list(window)}  # fmt: skip
        counts[split]["faces"] += 1
    by_file = {meta["file"]: stem for stem, meta in table.items()}
    items, outside = [], 0
    for example in type_examples:
        stem = by_file.get(example["file"])
        if example["split"] not in SPLITS or stem is None:
            continue
        box = to_crop(example["box"], table[stem])
        if box is None:
            outside += 1
            continue
        items.append({"id": example["id"], "stem": stem, "split": example["split"],
                      "label": example["label"], "box": box})  # fmt: skip
    counts["type_items"] = {split: sum(i["split"] == split for i in items) for split in SPLITS}
    counts["type_items"]["outside_the_crop"] = outside
    out.mkdir(parents=True, exist_ok=True)
    (out / FACES_FILE).write_text(json.dumps(table, indent=1) + "\n", encoding="utf-8")
    (out / TYPE_ITEMS_FILE).write_text(json.dumps(items, indent=1) + "\n", encoding="utf-8")
    (out / "export.json").write_text(json.dumps(counts, indent=1) + "\n", encoding="utf-8")
    return counts


def load_faces(folder: Path) -> dict:
    return json.loads((folder / FACES_FILE).read_text(encoding="utf-8"))


def read_face(folder: Path, stem: str, meta: dict) -> np.ndarray:
    """The saved crop as RGB uint8."""
    picture = cv2.imread(str(folder / "images" / meta["split"] / f"{stem}.jpg"))
    if picture is None:
        raise FileNotFoundError(folder / "images" / meta["split"] / f"{stem}.jpg")
    return np.ascontiguousarray(picture[:, :, ::-1])
