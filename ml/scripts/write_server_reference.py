r"""Part 5.2: the results the backend must reproduce, computed with the ml/ code (PyTorch, Ultralytics).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/write_server_reference.py [--photos 20]

N VALIDATION photos of ACNE04 and N of FFHQ-Wrinkle (never the test) go through every model: face box,
counted pimples, lesion types, wrinkle amount. Written to prepared/server_check/reference.json; the
backend compares itself with it: python -m app.scripts.check_models.
"""

import argparse
import json
import os
import sys
from datetime import datetime

import compare_models
import cv2
import numpy as np
import torch
from freeze_wrinkle_settings import load_model
from PIL import Image

from skincare_ml import config
from skincare_ml.faces import FaceDetector, crop_box
from skincare_ml.tiled_predict import predict_tiled
from skincare_ml.type_model import build_model, close_up, predict
from skincare_ml.unet import CHANNELS
from skincare_ml.unet_data import to_tensors
from skincare_ml.wrinkles import app_input, clean_marks, level, percent_of_face


def photo_files(count: int) -> list[str]:
    """Paths relative to the data folder; every k-th photo, so all grades / faces are covered."""
    acne = [f"sources/{p['file']}" for p in compare_models.load_photos("val")]
    manifest = json.loads((config.prepared_dir() / "manifests" / "segmentation.json")
                          .read_text(encoding="utf-8"))  # fmt: skip
    ffhq = [p["file"] for p in manifest["images"]
            if p["split"] == "val" and p["source"] == "ffhq_wrinkle"]  # fmt: skip
    return [f for files in (acne, ffhq) for f in files[:: max(1, len(files) // count)][:count]]


def find_photo(file: str):
    """The manifest paths are relative to the data folder or to one of its sub-folders."""
    data = config.data_dir()
    for base in (data, data / "sources", config.raw_dir()):
        if (base / file).exists():
            return base / file
    raise FileNotFoundError(file)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Reference results for the backend.")
    parser.add_argument("--photos", type=int, default=20, help="per dataset")
    args = parser.parse_args(argv)
    os.environ.setdefault("YOLO_AUTOINSTALL", "false")
    os.environ.setdefault("YOLO_VERBOSE", "false")
    from ultralytics import YOLO

    torch.set_num_threads(4)
    models = config.data_dir() / "models"
    settings = json.loads((config.data_dir() / "server_models" / "models.json")
                          .read_text(encoding="utf-8"))["models"]  # fmt: skip
    detector = FaceDetector(config.kit_dir() / "models" / compare_models.YUNET)
    yolo = YOLO(str(models / "yolo_pimples_final.onnx"), task="detect")
    saved = torch.load(models / "lesion_type_model.pt", map_location="cpu", weights_only=False)
    types = build_model(pretrained=False, architecture=saved["architecture"])
    types.load_state_dict(saved["state_dict"])
    unet = load_model(models / "unet_v2_state.pt")
    channel = CHANNELS.index("wrinkles")

    rows = []
    for file in photo_files(args.photos):
        path = find_photo(file)
        image = cv2.imread(str(path))
        found = detector.detect(image)
        if not found:
            rows.append({"file": str(path), "faces": 0})
            continue
        face = found[0]
        height, width = image.shape[:2]
        with Image.open(path) as photo:
            photo = photo.convert("RGB")
        left, top, right, bottom = crop_box(face, width, height, settings["pimples"]["margin"])
        crop = photo.crop((left, top, right, bottom))
        pimples = predict_tiled(yolo, crop, settings["pimples"]["count_cutoff"], device="cpu")
        boxes = (pimples.boxes + np.array([left, top, left, top])).tolist()
        probabilities = predict(types, [close_up(photo, box, saved["size"]) for box in boxes])
        picture, face_area = app_input(image, face)
        with torch.inference_mode():
            wrinkle = torch.sigmoid(unet(to_tensors(picture, picture)[0].unsqueeze(0)))[0, channel]
        w = settings["wrinkles"]
        percent = percent_of_face(clean_marks(wrinkle.numpy(), w["cutoff"], w["min_pixels"]), face_area)
        rows.append({"file": str(path), "faces": len(found), "size": [width, height],
                     "face": [face.x, face.y, face.width, face.height],
                     "boxes": boxes, "scores": pimples.scores.tolist(),
                     "types": probabilities.tolist(), "wrinkle_percent": percent,
                     "wrinkle_level": level(percent, w["mild_from_percent"],
                                            w["moderate_from_percent"])})  # fmt: skip
        print(f"{path.name}: {len(boxes)} pimples, wrinkles {percent:.2f}%", flush=True)
    out = config.prepared_dir() / "server_check"
    out.mkdir(parents=True, exist_ok=True)
    (out / "reference.json").write_text(
        json.dumps({"when": datetime.now().isoformat(), "photos": rows}) + "\n", encoding="utf-8")
    print(f"-> {out / 'reference.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
