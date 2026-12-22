r"""Build the run D dataset: training faces at the app's scale (Phase 3 Step 7.2, 2026-12-22).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/build_app_scale_data.py              # writes prepared\yolo_pimples_app
    python scripts/build_app_scale_data.py --preview 12 # + pictures of random training views

Every TRAINING photo with a YuNet face becomes one face crop (as the server crops it, face at most
1,100 px; the random size and damage are added while training, see skincare_ml/app_scale.py);
VALIDATION photos become the exact app view (face 1,000 px) in 1,024 px tiles, clean. Photos without
a face are left out (the app refuses them). Test photos are never read. YuNet's faces are saved once
in prepared\robustness\faces_trainval.json.
"""

import argparse
import json
import random
import sys

import cv2
import numpy as np

from skincare_ml import config
from skincare_ml.app_scale import FACES_FILE, app_view, export_app_scale, faces_of, normalised_xywh_to_xyxy

DATASET = "yolo_pimples_app"
YUNET = "face_detection_yunet_2023mar.onnx"


def preview(out, count: int, seed: int = 2026) -> None:
    """Random training views with their boxes, to check by eye (prepared\\yolo_pimples_app\\preview)."""
    folder = out / "preview"
    folder.mkdir(exist_ok=True)
    widths = json.loads((out / FACES_FILE).read_text(encoding="utf-8"))
    rng = random.Random(seed)
    for stem in rng.sample(sorted(widths), min(count, len(widths))):
        picture = cv2.imread(str(out / "images" / "train" / f"{stem}.jpg"))
        lines = (out / "labels" / "train" / f"{stem}.txt").read_text(encoding="utf-8").split()
        xywh = np.array(lines, dtype=float).reshape(-1, 5)[:, 1:]
        boxes = normalised_xywh_to_xyxy(xywh, picture.shape[1], picture.shape[0])
        view, boxes, face_width, applied = app_view(picture[:, :, ::-1], boxes, widths[stem], rng)
        view = np.ascontiguousarray(view[:, :, ::-1])
        for x1, y1, x2, y2 in boxes.astype(int):
            cv2.rectangle(view, (x1, y1), (x2, y2), (0, 255, 0), 1)
        name = f"{stem}_face{face_width:.0f}_{'-'.join(applied) or 'clean'}.jpg".replace(" ", "")
        cv2.imwrite(str(folder / name), view)
    print(f"preview -> {folder}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build the app-scale pimple dataset (run D).")
    parser.add_argument("--preview", type=int, default=0, help="also draw N random training views")
    args = parser.parse_args(argv)

    prepared = config.prepared_dir()
    out = prepared / DATASET
    if out.exists():
        if args.preview:
            preview(out, args.preview)
            return 0
        print(f"{out} already exists; delete it to build again")
        return 1
    manifest = json.loads((prepared / "manifests" / "pimples.json").read_text(encoding="utf-8"))
    photos = [i for i in manifest["images"] if i["split"] in ("train", "val")]
    sources = config.data_dir() / "sources"
    faces = faces_of(photos, sources, prepared / "robustness" / "faces_trainval.json",
                     config.kit_dir() / "models" / YUNET)  # fmt: skip
    counts = export_app_scale(manifest, faces, sources, out)
    print(json.dumps(counts, indent=1))
    if args.preview:
        preview(out, args.preview)
    return 0


if __name__ == "__main__":
    sys.exit(main())
