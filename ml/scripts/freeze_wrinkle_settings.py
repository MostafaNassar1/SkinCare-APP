r"""Part 4.3: score the chosen wrinkle settings on VALIDATION and freeze them.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/freeze_wrinkle_settings.py

Settings chosen with the student on 2026-11-29 (DATASETS.md): cutoff 0.60 (the amount of wrinkles is
almost unbiased on original and phone-like photos), specks under 30 px dropped, mild from 1.0% of the
face box, moderate from 2.5%, no severe level. Writes C:\SkinCareData\models\wrinkle_settings.json;
refuses to change an existing file. final_test_wrinkles.py then runs once on the test photos.
"""

import argparse
import hashlib
import json
import sys
from datetime import datetime

import cv2
import numpy as np
import torch

from skincare_ml import config
from skincare_ml.faces import FaceDetector
from skincare_ml.segmentation_data import load_sample, unet_crop_box
from skincare_ml.unet import CHANNELS, UNet
from skincare_ml.unet_data import SIZE, load_index, phone_like, place, placement, to_tensors
from skincare_ml.wrinkles import clean_marks, count_photo, level, summarise

SETTINGS = "wrinkle_settings.json"
WEIGHTS = "unet_v2_state.pt"
YUNET = "face_detection_yunet_2023mar.onnx"
CONDITIONS = ("original", "phone-like")


def sha256(path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_photos(split: str) -> list[dict]:
    """The FFHQ-Wrinkle photos of a split: stored crop, labels, and the area of YuNet's face box in
    pixels of the stored crop (found on the original photo, as the app does)."""
    folder = config.prepared_dir() / "unet_data_v2"
    manifest = json.loads((config.prepared_dir() / "manifests" / "segmentation.json")
                          .read_text(encoding="utf-8"))  # fmt: skip
    entries = {e["file"]: e for e in manifest["images"]}
    detector = FaceDetector(config.kit_dir() / "models" / YUNET)
    photos = []
    for item in load_index(folder):
        if item["split"] != split or item["source"] != "ffhq_wrinkle":
            continue
        image = load_sample(entries[item["file"]], config.data_dir()).image
        face = detector.detect(image)[0]
        height, width = image.shape[:2]
        left, _, right, _ = unet_crop_box(face, width, height)
        scale = item["size"][0] / (right - left)
        photos.append({"file": item["image"], "image": cv2.imread(str(folder / item["image"])),
                       "labels": cv2.imread(str(folder / item["labels"])),
                       "face_area": face.width * face.height * scale * scale})  # fmt: skip
    return photos


def load_model(path) -> UNet:
    model = UNet(pretrained=False)
    model.load_state_dict(torch.load(path, map_location="cpu", weights_only=True)["state_dict"])
    return model.eval()


def score(model: UNet, photos: list[dict], condition: str, settings: dict) -> list[dict]:
    channel = list(CHANNELS).index("wrinkles")
    rows = []
    for number, photo in enumerate(photos):
        image = photo["image"]
        if condition == "phone-like":  # the same random copy of a photo in every run
            image = phone_like(image, np.random.default_rng(number))
        matrix = placement(image.shape[1], image.shape[0])
        picture, labels = place(image, photo["labels"], matrix)
        tensor, _ = to_tensors(picture, labels)
        with torch.inference_mode():
            probability = torch.sigmoid(model(tensor.unsqueeze(0)))[0, channel].numpy()
        marks = clean_marks(probability, settings["cutoff"], settings["min_pixels"])
        zoom = float(np.hypot(matrix[0, 0], matrix[0, 1]))
        rows.append({"file": photo["file"]} | count_photo(
            marks, labels[..., 0] == 1, photo["face_area"] * zoom * zoom))  # fmt: skip
    return rows


def same_level_in_both(first: list[dict], second: list[dict], limits) -> float:
    """Share of faces with the same level on the original and on the phone-like photo."""
    same = [level(a["percent"], *limits) == level(b["percent"], *limits)
            for a, b in zip(first, second, strict=True)]  # fmt: skip
    return round(float(np.mean(same)), 3)


def evaluate(model: UNet, photos: list[dict], settings: dict) -> dict:
    limits = (settings["mild_from_percent"], settings["moderate_from_percent"])
    rows = {name: score(model, photos, name, settings) for name in CONDITIONS}
    report = {name: summarise(rows[name], *limits) for name in CONDITIONS}
    report["same_level_original_and_phone_like"] = same_level_in_both(
        rows["original"], rows["phone-like"], limits)  # fmt: skip
    return report


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Freeze the wrinkle settings.")
    parser.parse_args(argv)
    models = config.data_dir() / "models"
    target = models / SETTINGS
    if target.exists():
        parser.error(f"{target} already exists: frozen settings are never changed")
    torch.set_num_threads(4)
    settings = {"cutoff": 0.60, "min_pixels": 30, "input_size": SIZE, "channel": "wrinkles",
                "amount": "marked area as % of YuNet's face box",
                "mild_from_percent": 1.0, "moderate_from_percent": 2.5, "severe": None}  # fmt: skip
    report = evaluate(load_model(models / WEIGHTS), load_photos("val"), settings)
    frozen = {"frozen_at": datetime.now().isoformat(),
              "model": {"file": WEIGHTS, "sha256": sha256(models / WEIGHTS)},
              "data_index_sha256": sha256(config.prepared_dir() / "unet_data_v2" / "index.json"),
              "settings": settings, "validation": report}  # fmt: skip
    target.write_text(json.dumps(frozen, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(report, indent=1), f"\n-> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
