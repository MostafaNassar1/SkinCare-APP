r"""Robustness benchmark of the pimple finder on VALIDATION faces (Phase 3 Step 7.1, 2026-12-22).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/robustness_benchmark.py --model C=yolo_pimples_final.pt          # the baseline
    python scripts/robustness_benchmark.py --model C=yolo_pimples_final.pt --limit 3 --only clean
    python scripts/robustness_benchmark.py --model new=...pt --model C=yolo_pimples_final.pt

Every model is scored as the app runs it (skincare_ml/robustness.py) on the clean faces and on
every damage of skincare_ml/degradations.CONDITIONS, with the cutoffs and grade limits frozen in
C:\SkinCareData\models\pimple_detector_settings.json, so a new model is compared on exactly the same
damaged faces. Test photos are never used here (they are frozen; Step 7.7 decides the final test).
YuNet's faces are saved once (prepared/robustness/faces_val.json); predictions are saved after
every condition (prepared/robustness/predictions_<model>.pkl), so an interrupted run continues
where it stopped and models can be compared photo by photo later.
Writes prepared/robustness/benchmark_<time>.json and prints one table per model.
"""

import argparse
import json
import os
import pickle
import sys
import time
from datetime import datetime
from pathlib import Path

import cv2
import numpy as np
from PIL import Image

from skincare_ml import config
from skincare_ml.degradations import CONDITIONS, apply
from skincare_ml.robustness import app_crop, ranges, summarise
from skincare_ml.tiled_predict import predict_tiled

FLOOR = 0.01  # lowest confidence kept (as compare_models.py), so AP50 sees the whole curve
YUNET = "face_detection_yunet_2023mar.onnx"


def load_validation() -> list[dict]:
    manifest = config.prepared_dir() / "manifests" / "pimples.json"
    images = json.loads(manifest.read_text(encoding="utf-8"))["images"]
    return sorted((i for i in images if i["split"] == "val"), key=lambda i: i["file"])


def faces_of(photos: list[dict], sources: Path, cache: Path) -> dict[str, list[float]]:
    """file -> YuNet's best face (x, y, width, height, original pixels); photos without one are
    absent (the app would ask for another photo)."""
    if cache.is_file():
        return json.loads(cache.read_text(encoding="utf-8"))
    from skincare_ml.faces import FaceDetector

    detector = FaceDetector(config.kit_dir() / "models" / YUNET)
    faces = {}
    for image in photos:
        picture = cv2.imread(str(sources / image["file"]))
        found = detector.detect(picture) if picture is not None else []
        if found:
            best = found[0]
            faces[image["file"]] = [best.x, best.y, best.width, best.height]
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps(faces, indent=1) + "\n", encoding="utf-8")
    return faces


def prepared_faces(photos: list[dict], faces: dict, sources: Path) -> list[dict]:
    """Every validation face as the server prepares it (read once, damaged per condition)."""
    prepared = []
    for image in photos:
        if image["file"] not in faces:
            continue
        picture = cv2.imread(str(sources / image["file"]))[:, :, ::-1]  # RGB
        truth = np.array([b["box"] for b in image["boxes"]], dtype=float).reshape(-1, 4)
        crop, boxes, face_width = app_crop(picture, truth, faces[image["file"]])
        prepared.append({"file": image["file"], "crop": crop, "truth": boxes,
                         "face_width": face_width, "expert_grade": image["expert_grade"]})  # fmt: skip
    return prepared


def run_condition(model, condition, faces: list[dict], device) -> list[dict]:
    rows = []
    for face in faces:
        damaged, factor = apply(condition, face["crop"], face["face_width"], face["file"])
        found = predict_tiled(model, Image.fromarray(damaged), FLOOR, device=device)
        rows.append({"file": face["file"], "pred": found.boxes, "scores": found.scores,
                     "truth": face["truth"] * factor, "face_width": face["face_width"] * factor,
                     "expert_grade": face["expert_grade"]})  # fmt: skip
    return rows


def parse_model(text: str) -> tuple[str, Path]:
    name, _, file = text.partition("=")
    if not name or not file:
        raise argparse.ArgumentTypeError("use NAME=FILE")
    path = Path(file)
    return name, path if path.is_absolute() else config.data_dir() / "models" / file


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Score pimple finders on damaged validation faces.")
    parser.add_argument("--model", type=parse_model, action="append", required=True)
    parser.add_argument("--only", action="append", help="only these condition names (repeatable)")
    parser.add_argument("--limit", type=int, help="only the first N faces (a quick look; not saved"
                        " as predictions)")  # fmt: skip
    parser.add_argument("--bootstrap", type=int, default=1000, help="draws for 95%% ranges")
    parser.add_argument("--device", default="cpu")
    args = parser.parse_args(argv)
    conditions = [c for c in CONDITIONS if not args.only or c.name in args.only]
    if not conditions:
        parser.error("no condition matches --only")

    os.environ.setdefault("YOLO_AUTOINSTALL", "false")
    os.environ.setdefault("YOLO_VERBOSE", "false")
    from ultralytics import YOLO

    out = config.prepared_dir() / "robustness"
    settings = json.loads((config.data_dir() / "models" / "pimple_detector_settings.json")
                          .read_text(encoding="utf-8"))  # fmt: skip
    sources = config.data_dir() / "sources"
    photos = load_validation()
    faces = faces_of(photos, sources, out / "faces_val.json")
    prepared = prepared_faces(photos, faces, sources)[: args.limit]
    print(f"{len(prepared)} validation faces ({len(photos) - len(faces)} photos without a face)")

    report = {"when": datetime.now().isoformat(), "split": "val", "faces": len(prepared),
              "settings": {k: settings[k] for k in ("display_cutoff", "count_cutoff",
                                                    "grade_limits")},
              "models": {}}  # fmt: skip
    for name, path in args.model:
        model = YOLO(str(path))
        saved = out / f"predictions_{name}.pkl"
        done = {}
        if args.limit is None and saved.is_file():
            with open(saved, "rb") as file:
                done = pickle.load(file)
            if done.get("model") != str(path):
                parser.error(f"{saved} belongs to another model file: delete it or rename the model")
        predictions = done.get("conditions", {})
        report["models"][name] = {"file": str(path), "conditions": {}}
        print(f"\n{name} ({path.name})")
        print(f"{'condition':22} severity  acne found  dots right  pimples found  AP50   seconds")
        for condition in conditions:
            started = time.time()
            rows = predictions.get(condition.name)
            if rows is None:
                rows = run_condition(model, condition, prepared, args.device)
                if args.limit is None:
                    predictions[condition.name] = rows
                    with open(saved, "wb") as file:
                        pickle.dump({"model": str(path), "conditions": predictions}, file)
            result = summarise(rows, settings)
            result["ranges_95"] = ranges(rows, settings, args.bootstrap)
            result["group"] = condition.group
            report["models"][name]["conditions"][condition.name] = result
            print(f"{condition.name:22} {result['severity_agreement']:7.1%}  "
                  f"{result['acne_found']:9.1%}  {result['dots_precision']:9.1%}  "
                  f"{result['dots_recall']:12.1%}  {result['AP50_box']:.3f}  "
                  f"{time.time() - started:6.0f}", flush=True)  # fmt: skip

    out.mkdir(parents=True, exist_ok=True)
    target = out / f"benchmark_{datetime.now():%Y%m%d_%H%M%S}.json"
    target.write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print(f"-> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
