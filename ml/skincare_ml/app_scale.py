r"""Training data at the APP's scale with fresh random damage (Phase 3 Step 7.2, decided 2026-12-22).

The Step 7.1 benchmark showed run C finds 48% of the pimples on clean app-sized faces but only
23-30% on blurred, shaken, small or noisy ones: it stays right where it marks (85-90%) but goes quiet.
Two causes in how C was trained:
- SCALE: C learned on tiles of the full-resolution photos (faces ~1,900 px), but the server shrinks
  every face to at most 1,000 px (backend photo_checks.DETAILED_FACE) and screenshots give 400-700
  px faces, so in the app a pimple looks half the size, or less, of what C learned.
- DAMAGE: C saw ONE fixed phone-like copy per tile (light blur, shrink, JPEG); no shaking, no noise.

Here (run D):
1. `scripts/build_app_scale_data.py` saves, once, every TRAINING face as the server crops it (YuNet
   face + 20% margin) with the face at most STORE_FACE_WIDTH px; validation tiles are the exact app
   view (face 1,000 px, 1,024 px tiles), clean, only to follow training.
2. Every time a training face is read (`AppScaleDataset`, every epoch anew):
   - a face width is drawn (`draw_face_width`): about half the time ~1,000 px (most phone photos are
     shrunk to exactly that), otherwise 400-1,000 px (small faces, screenshots);
   - if the face crop is larger than one tile, a random 1,024 px window is taken (the app cuts big
     crops into 1,024 px tiles); a smaller crop is used whole and enlarged to 1,024 by Ultralytics,
     exactly as the app's prediction does;
   - DAMAGE_SHARE of the faces get a random mix of damage (`random_damage`): out of focus, shaking,
     sensor noise or low light, exposure, JPEG. Never a hue change (redness is information).
   The boxes follow the resize and the window; damage never moves a pimple.
3. Two benchmark damages are NEVER used for training: "screenshot" and "beauty mode". If the new model
   also improves on them, it learned robustness, not our list (honest check for the report).
"""

import json
import math
import random
from copy import deepcopy
from pathlib import Path

import cv2
import numpy as np

from skincare_ml.degradations import brightness, gaussian_blur, jpeg, low_light, motion_blur, sensor_noise
from skincare_ml.robustness import APP_FACE_WIDTH, app_crop
from skincare_ml.yolo_tiles import MIN_VISIBLE, TILE, boxes_in_tile, tile_origins, yolo_lines

STORE_FACE_WIDTH = 1100  # stored training faces: a little above the app's 1,000 px, never enlarged
SMALLEST_FACE = 400  # screenshots of a face are ~430-740 px (the student's examples, 2026-12-22)
APP_SIZE_SHARE = 0.45  # share of draws at the app's usual size (950-1,050 px)
DAMAGE_SHARE = 0.7  # share of training faces that get damage; the rest stay clean
FACES_FILE = "faces.json"  # face width (stored pixels) of every training crop
NEVER_TRAINED = ("screenshot", "beauty mode")  # benchmark groups kept unseen on purpose


def draw_face_width(rng: random.Random) -> float:
    """The face width (px) a training face is shown at this time."""
    if rng.random() < APP_SIZE_SHARE:
        return rng.uniform(950, 1050)
    # log-uniform: as many faces between 400 and 630 px as between 630 and 1,000 px
    return math.exp(rng.uniform(math.log(SMALLEST_FACE), math.log(APP_FACE_WIDTH)))


def random_damage(image: np.ndarray, face_width: float, rng: random.Random) -> tuple[np.ndarray, list[str]]:
    """A random mix of everyday photo problems (RGB uint8, same size). Strengths cover the benchmark's
    range (skincare_ml/degradations.CONDITIONS) without copying its fixed values. Returns the
    picture and the names of what was applied (for tests and the preview)."""
    applied = []
    out = image
    if rng.random() < 0.35:
        out = gaussian_blur(out, face_width, rng.uniform(0.0002, 0.004))
        applied.append("out of focus")
    if rng.random() < 0.25:
        out = motion_blur(out, face_width, rng.uniform(0.003, 0.03), rng.uniform(0, 180))
        applied.append("shaking")
    noise = np.random.default_rng(rng.randrange(2**32))
    roll = rng.random()
    if roll < 0.3:
        out = sensor_noise(out, rng.uniform(2.0, 12.0), noise)
        applied.append("noise")
    elif roll < 0.45:
        out = low_light(out, rng.uniform(4.0, 16.0), noise)
        applied.append("low light")
    if rng.random() < 0.3:
        out = brightness(out, rng.uniform(0.6, 1.4))
        applied.append("exposure")
    if rng.random() < 0.6 or not applied:  # at least one problem
        out = jpeg(out, rng.randint(25, 90))
        applied.append("jpeg")
    return out, applied


def app_view(image: np.ndarray, boxes: np.ndarray, face_width: float, rng: random.Random,
             damage: bool = True) -> tuple[np.ndarray, np.ndarray, float, list[str]]:  # fmt: skip
    """One training view of a stored face crop: (picture, boxes x1 y1 x2 y2 in its pixels, face width
    in its pixels, damage applied). Shrinks (never enlarges) to a drawn face width, takes a random
    tile-sized window of a large crop, then maybe damages it."""
    target = draw_face_width(rng)
    scale = min(1.0, target / face_width)
    boxes = np.asarray(boxes, dtype=float).reshape(-1, 4)
    if scale < 1.0:
        height, width = image.shape[:2]
        size = (max(1, round(width * scale)), max(1, round(height * scale)))
        image = cv2.resize(image, size, interpolation=cv2.INTER_AREA)
        boxes = boxes * np.array([size[0] / width, size[1] / height] * 2)
        face_width = face_width * size[0] / width
    height, width = image.shape[:2]
    size_x, size_y = min(TILE, width), min(TILE, height)
    left = rng.randint(0, width - size_x)
    top = rng.randint(0, height - size_y)
    if (size_x, size_y) != (width, height):
        image = image[top : top + size_y, left : left + size_x].copy()
        boxes = np.array(boxes_in_tile(boxes.tolist(), left, top, size_x, size_y, MIN_VISIBLE),
                         dtype=float).reshape(-1, 4)  # fmt: skip
    applied = []
    if damage and rng.random() < DAMAGE_SHARE:
        image, applied = random_damage(image, face_width, rng)
    return image, boxes, face_width, applied


# ---------------------------------------------------------------------------------------------
# Building the dataset (scripts/build_app_scale_data.py)


def faces_of(photos: list[dict], sources: Path, cache: Path, detector_file: Path) -> dict[str, list[float]]:
    """file -> YuNet's best face (x, y, width, height, original pixels), saved once in `cache`;
    photos without a face are absent (the app would ask for another photo)."""
    if cache.is_file():
        known = json.loads(cache.read_text(encoding="utf-8"))
        if all(p["file"] in known.get("checked", []) for p in photos):
            return known["faces"]
    from skincare_ml.faces import FaceDetector

    detector = FaceDetector(detector_file)
    faces = {}
    for image in photos:
        picture = cv2.imread(str(sources / image["file"]))
        found = detector.detect(picture) if picture is not None else []
        if found:
            best = found[0]
            faces[image["file"]] = [best.x, best.y, best.width, best.height]
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps({"checked": sorted(p["file"] for p in photos), "faces": faces},
                                indent=1) + "\n", encoding="utf-8")  # fmt: skip
    return faces


def export_app_scale(manifest: dict, faces: dict, sources: Path, out: Path) -> dict:
    """Write the run D dataset; returns counts. Refuses to write into an existing one.
    train: one face crop per photo (face <= STORE_FACE_WIDTH) + faces.json;
    val: the exact app view (face <= 1,000 px) cut into 1,024 px tiles, clean."""
    if out.exists():
        raise FileExistsError(f"{out} already exists; delete it to export again")
    counts = {"train": {"faces": 0, "boxes": 0, "no_face": 0},
              "val": {"tiles": 0, "boxes": 0, "no_face": 0}}  # fmt: skip
    face_widths = {}
    for image in manifest["images"]:
        split = image["split"]
        if split not in counts:
            continue  # test photos stay frozen
        if image["file"] not in faces:
            counts[split]["no_face"] += 1
            continue
        picture = cv2.imread(str(sources / image["file"]))
        truth = np.array([b["box"] for b in image["boxes"]], dtype=float).reshape(-1, 4)
        stem = Path(image["file"]).stem
        if split == "train":
            crop, boxes, face_width = app_crop(picture, truth, faces[image["file"]], STORE_FACE_WIDTH)
            _write(out, "train", stem, crop, boxes)
            face_widths[stem] = round(float(face_width), 2)
            counts["train"]["faces"] += 1
            counts["train"]["boxes"] += len(boxes)
            continue
        crop, boxes, _ = app_crop(picture, truth, faces[image["file"]])
        height, width = crop.shape[:2]
        for top in tile_origins(height):
            for left in tile_origins(width):
                size_x, size_y = min(TILE, width), min(TILE, height)
                inside = np.array(boxes_in_tile(boxes.tolist(), left, top, size_x, size_y),
                                  dtype=float).reshape(-1, 4)  # fmt: skip
                tile = crop[top : top + size_y, left : left + size_x]
                _write(out, "val", f"{stem}_{left}_{top}", tile, inside)
                counts["val"]["tiles"] += 1
                counts["val"]["boxes"] += len(inside)
    (out / FACES_FILE).write_text(json.dumps(face_widths, indent=1) + "\n", encoding="utf-8")
    (out / "export.json").write_text(json.dumps(counts, indent=1) + "\n", encoding="utf-8")
    return counts


def _write(out: Path, folder: str, name: str, picture: np.ndarray, boxes: np.ndarray) -> None:
    """`picture` is BGR (as cv2 reads it); boxes x1 y1 x2 y2 in its pixels."""
    height, width = picture.shape[:2]
    image_path = out / "images" / folder / f"{name}.jpg"
    image_path.parent.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(image_path), picture, [cv2.IMWRITE_JPEG_QUALITY, 95])
    lines = yolo_lines(np.asarray(boxes).reshape(-1, 4).tolist(), width, height)
    label_path = out / "labels" / folder / f"{name}.txt"
    label_path.parent.mkdir(parents=True, exist_ok=True)
    label_path.write_text("\n".join(lines) + ("\n" if lines else ""), encoding="utf-8")


# ---------------------------------------------------------------------------------------------
# Training (scripts/train_yolo.py --run D)


def xyxy_to_normalised_xywh(boxes: np.ndarray, width: int, height: int) -> np.ndarray:
    boxes = np.asarray(boxes, dtype=np.float32).reshape(-1, 4)
    out = np.empty_like(boxes)
    out[:, 0] = (boxes[:, 0] + boxes[:, 2]) / 2 / width
    out[:, 1] = (boxes[:, 1] + boxes[:, 3]) / 2 / height
    out[:, 2] = (boxes[:, 2] - boxes[:, 0]) / width
    out[:, 3] = (boxes[:, 3] - boxes[:, 1]) / height
    return out


def normalised_xywh_to_xyxy(boxes: np.ndarray, width: int, height: int) -> np.ndarray:
    boxes = np.asarray(boxes, dtype=np.float64).reshape(-1, 4)
    cx, cy, w, h = boxes[:, 0] * width, boxes[:, 1] * height, boxes[:, 2] * width, boxes[:, 3] * height
    return np.stack([cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2], axis=1)


def app_scale_dataset_class(repeats: int = 1):
    """AppScaleDataset, built on Ultralytics' YOLODataset (imported only when training).
    `repeats`: every face is read that many times per epoch (each time a NEW size, window and damage),
    so runs that start from general weights see enough views without validating after every ~700
    (runs E-H, Phase 3 Step 7.3); run D keeps 1."""
    from ultralytics.data.dataset import YOLODataset

    if repeats < 1:
        raise ValueError("repeats must be at least 1")

    class AppScaleDataset(YOLODataset):
        """Training faces shown at a random app-like size with fresh random damage on every read.
        Mosaic and Ultralytics' own augmentations still run afterwards (on our view)."""

        views_per_face = repeats

        def __len__(self) -> int:
            return len(self.labels) * self.views_per_face

        def __init__(self, *args, **kwargs):
            super().__init__(*args, **kwargs)
            folder = Path(self.im_files[0]).parents[2]
            widths = json.loads((folder / FACES_FILE).read_text(encoding="utf-8"))
            self.face_widths = [widths[Path(f).stem] for f in self.im_files]
            self.rng = None  # seeded from Ultralytics' seeded `random` at the first read
            # printed (not logged) so it shows even with --epoch-confidence: proof in the run's log
            print(f"app-scale data: {len(self.im_files)} training faces x {self.views_per_face} "
                  f"views per epoch, random size {SMALLEST_FACE}-1050 px + random damage on "
                  f"{DAMAGE_SHARE:.0%} of the reads", flush=True)  # fmt: skip

        def get_image_and_label(self, index: int) -> dict:
            index %= len(self.labels)  # the same face again, seen anew
            if self.rng is None:
                self.rng = random.Random(random.getrandbits(64))
            label = deepcopy(self.labels[index])
            label.pop("shape", None)
            picture = cv2.imread(self.im_files[index])
            if picture is None:
                raise FileNotFoundError(f"Image Not Found {self.im_files[index]}")
            height, width = picture.shape[:2]
            boxes = normalised_xywh_to_xyxy(label["bboxes"], width, height)
            rgb, boxes, _, _ = app_view(picture[:, :, ::-1], boxes, self.face_widths[index], self.rng)
            view = np.ascontiguousarray(rgb[:, :, ::-1])  # back to BGR, as Ultralytics expects
            h0, w0 = view.shape[:2]
            ratio = self.imgsz / max(h0, w0)  # long side to imgsz, as BaseDataset.load_image
            if ratio != 1:
                view = cv2.resize(view, (min(math.ceil(w0 * ratio), self.imgsz),
                                         min(math.ceil(h0 * ratio), self.imgsz)),
                                  interpolation=cv2.INTER_LINEAR)  # fmt: skip
            label["img"], label["ori_shape"], label["resized_shape"] = view, (h0, w0), view.shape[:2]
            label["ratio_pad"] = (view.shape[0] / h0, view.shape[1] / w0)
            label["bboxes"] = xyxy_to_normalised_xywh(boxes, w0, h0)
            label["cls"] = np.zeros((len(boxes), 1), dtype=np.float32)
            label["segments"] = []
            self.buffer.append(index)  # mosaic draws its partners from here
            if len(self.buffer) > self.max_buffer_length:
                self.buffer.pop(0)
            return self.update_labels_info(label)

    return AppScaleDataset


def app_scale_trainer_class(repeats: int = 1):
    """A DetectionTrainer whose TRAINING set is an AppScaleDataset (validation unchanged)."""
    from ultralytics.models.yolo.detect import DetectionTrainer
    from ultralytics.utils import colorstr
    from ultralytics.utils.torch_utils import unwrap_model

    dataset_class = app_scale_dataset_class(repeats)

    class AppScaleTrainer(DetectionTrainer):
        def build_dataset(self, img_path, mode="train", batch=None):
            if mode != "train":
                return super().build_dataset(img_path, mode, batch)
            return dataset_class(img_path=img_path, imgsz=self.args.imgsz, batch_size=batch,
                                 augment=True, hyp=self.args, rect=False, cache=None,
                                 single_cls=self.args.single_cls or False,
                                 stride=max(int(unwrap_model(self.model).stride.max()), 32),
                                 pad=0.0, prefix=colorstr("train: "), task=self.args.task,
                                 classes=self.args.classes, data=self.data,
                                 fraction=self.args.fraction)  # fmt: skip

    return AppScaleTrainer
