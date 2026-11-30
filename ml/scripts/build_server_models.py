r"""Part 5.2: collect what the backend needs to scan a photo into C:\SkinCareData\server_models\.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/build_server_models.py

Copies the four ONNX files and writes models.json: their SHA-256 (the backend refuses a file that is
not the recorded one), the frozen settings and a version name (saved with every scan). Everything
comes from the frozen settings files; nothing is decided here.
"""

import argparse
import hashlib
import json
import shutil
import sys
from datetime import datetime
from pathlib import Path

from skincare_ml import config
from skincare_ml.faces import DETECTION_MAX_SIDE, MIN_SCORE
from skincare_ml.segmentation_data import CROP_MARGINS
from skincare_ml.tiled_predict import MAX_DETECTIONS, MERGE_IOU
from skincare_ml.type_model import CLOSE_UP
from skincare_ml.unet_data import SIZE, STORED_SIDE
from skincare_ml.yolo_tiles import OVERLAP, TILE

VERSION = "2026-11-29"
FACE_MARGIN = 0.2  # compare_models.FACE_MARGIN
TILE_NMS_IOU = 0.7  # tiled_predict._run


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8"))


def manifest(models: Path) -> dict:
    pimples, wrinkles = read(models / "pimple_detector_settings.json"), read(
        models / "wrinkle_settings.json")  # fmt: skip
    types = read(models / "lesion_type_final.onnx.json")
    frozen = wrinkles["settings"]
    return {
        "face": {"detection_max_side": DETECTION_MAX_SIDE, "min_score": MIN_SCORE},
        "pimples": {"margin": FACE_MARGIN, "tile": TILE, "overlap": OVERLAP,
                    "tile_nms_iou": TILE_NMS_IOU, "merge_iou": MERGE_IOU,
                    "max_detections": MAX_DETECTIONS,
                    "display_cutoff": pimples["display_cutoff"],
                    "count_cutoff": pimples["count_cutoff"],
                    "mild_up_to": pimples["grade_limits"]["mild_up_to"],
                    "moderate_up_to": pimples["grade_limits"]["moderate_up_to"]},
        "types": {"classes": types["classes"], "size": types["size"],
                  "close_up_scale": CLOSE_UP[0], "close_up_min": CLOSE_UP[1]},
        "wrinkles": {"margins": CROP_MARGINS, "crop_longest_side": STORED_SIDE, "input_size": SIZE,
                     "cutoff": frozen["cutoff"], "min_pixels": frozen["min_pixels"],
                     "mild_from_percent": frozen["mild_from_percent"],
                     "moderate_from_percent": frozen["moderate_from_percent"]},
    }  # fmt: skip


def main(argv: list[str] | None = None) -> int:
    argparse.ArgumentParser(description="Collect the server's models.").parse_args(argv)
    models = config.data_dir() / "models"
    files = {"face": config.kit_dir() / "models" / "face_detection_yunet_2023mar.onnx",
             "pimples": models / "yolo_pimples_final.onnx",
             "types": models / "lesion_type_final.onnx",
             "wrinkles": models / "unet_wrinkles_final.onnx"}  # fmt: skip
    for name in ("pimples", "types", "wrinkles"):  # exactly the files that passed their checks
        record = read(models / f"{files[name].name}.json")
        if record["sha256"] != sha256(files[name]) or not record["check"]["same"]:
            print(f"{files[name]} is not the checked export", file=sys.stderr)
            return 1
    out = config.data_dir() / "server_models"
    out.mkdir(parents=True, exist_ok=True)
    settings = manifest(models)
    for name, path in files.items():
        shutil.copyfile(path, out / path.name)
        settings[name] = {"file": path.name, "sha256": sha256(out / path.name)} | settings[name]
    result = {"version": VERSION, "made": datetime.now().isoformat(), "models": settings}
    (out / "models.json").write_text(json.dumps(result, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(result, indent=1), f"\n-> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
