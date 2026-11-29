r"""Part 4.4: export the frozen wrinkle model to ONNX for the server and prove it gives the same result.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/export_wrinkle_onnx.py [--photo C:\path\selfie.jpg]

Reads C:\SkinCareData\models\wrinkle_settings.json, checks the weights' SHA-256, and writes
unet_wrinkles_final.onnx (1 x 3 x 512 x 512, RGB 0-1 -> 1 x 1 x 512 x 512 probability of a wrinkle)
plus unet_wrinkles_final.onnx.json. ONLY the wrinkle output is exported: the rejected dark-patch
output cannot be used by mistake.

The check uses VALIDATION photos (never the test), the app's way: original photo -> YuNet -> crop ->
512 px -> model -> cutoff -> amount -> level.
- PyTorch and ONNX on the same input: same probabilities, amounts and levels.
- The app's path against the stored training crops (JPEG copies): the amount must not move.
Also measures the time of one scan on this CPU (model part only, after the face is found).
"""

import argparse
import json
import sys
import time
from datetime import datetime
from pathlib import Path

import cv2
import numpy as np
import onnxruntime
import torch
from freeze_wrinkle_settings import SETTINGS, YUNET, load_model, load_photos, sha256
from torch import nn

from skincare_ml import config
from skincare_ml.faces import FaceDetector
from skincare_ml.segmentation_data import load_sample
from skincare_ml.unet import CHANNELS, UNet
from skincare_ml.unet_data import SIZE, load_index, place, placement, to_tensors
from skincare_ml.wrinkles import app_input, clean_marks, level, percent_of_face

ONNX_FILE = "unet_wrinkles_final.onnx"
SAME_PROBABILITY = 0.001
SAME_PERCENT = 0.005  # points of the face box


class WrinklesOnly(nn.Module):
    """The U-Net with one output: the probability of a wrinkle (the sigmoid is inside)."""

    def __init__(self, unet: UNet):
        super().__init__()
        self.unet = unet
        self.channel = CHANNELS.index("wrinkles")

    def forward(self, x):
        return torch.sigmoid(self.unet(x)[:, self.channel : self.channel + 1])


def export(model: nn.Module, target: Path, size: int = SIZE) -> None:
    torch.onnx.export(model.eval(), (torch.zeros(1, 3, size, size),), str(target), opset_version=17,
                      input_names=["photo"], output_names=["wrinkles"], dynamo=False)  # fmt: skip


def load_onnx(path: Path, threads: int = 4) -> onnxruntime.InferenceSession:
    options = onnxruntime.SessionOptions()
    options.intra_op_num_threads = threads
    return onnxruntime.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])


def run_onnx(session, tensor: torch.Tensor) -> np.ndarray:
    return session.run(None, {"photo": tensor.unsqueeze(0).numpy()})[0][0, 0]


def result(probability: np.ndarray, face_area: float, settings: dict) -> tuple[float, str]:
    marks = clean_marks(probability, settings["cutoff"], settings["min_pixels"])
    percent = percent_of_face(marks, face_area)
    return percent, level(percent, settings["mild_from_percent"], settings["moderate_from_percent"])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Export the frozen wrinkle model to ONNX.")
    parser.add_argument("--photo", type=Path, help="one more photo to show (nothing is saved)")
    args = parser.parse_args(argv)
    models = config.data_dir() / "models"
    frozen = json.loads((models / SETTINGS).read_text(encoding="utf-8"))
    settings = frozen["settings"]
    weights = models / frozen["model"]["file"]
    if sha256(weights) != frozen["model"]["sha256"]:
        parser.error(f"{weights} is not the frozen model (SHA-256 differs)")

    torch.set_num_threads(4)
    model = WrinklesOnly(load_model(weights)).eval()
    target = models / ONNX_FILE
    export(model, target)
    print(f"exported -> {target}", flush=True)

    session = load_onnx(target)
    detector = FaceDetector(config.kit_dir() / "models" / YUNET)
    manifest = json.loads((config.prepared_dir() / "manifests" / "segmentation.json")
                          .read_text(encoding="utf-8"))  # fmt: skip
    entries = {e["file"]: e for e in manifest["images"]}
    items = [i for i in load_index(config.prepared_dir() / "unet_data_v2")
             if i["split"] == "val" and i["source"] == "ffhq_wrinkle"]  # fmt: skip
    largest, percents, levels_differ = 0.0, [], 0
    stored_difference, stored_levels_differ, seconds = [], 0, []
    for item, photo in zip(items, load_photos("val"), strict=True):
        image = load_sample(entries[item["file"]], config.data_dir()).image
        face = detector.detect(image)[0]
        began = time.perf_counter()
        picture, face_area = app_input(image, face)
        tensor, _ = to_tensors(picture, picture)
        ours = run_onnx(session, tensor)
        percent, our_level = result(ours, face_area, settings)
        seconds.append(time.perf_counter() - began)
        with torch.inference_mode():
            theirs = model(tensor.unsqueeze(0))[0, 0].numpy()
        largest = max(largest, float(np.abs(ours - theirs).max()))
        torch_percent, torch_level = result(theirs, face_area, settings)
        percents.append(abs(percent - torch_percent))
        levels_differ += our_level != torch_level

        stored = photo["image"]
        matrix = placement(stored.shape[1], stored.shape[0])
        stored_picture, _ = place(stored, np.zeros_like(stored), matrix)
        stored_tensor, _ = to_tensors(stored_picture, stored_picture)
        zoom = float(np.hypot(matrix[0, 0], matrix[0, 1]))
        stored_percent, stored_level = result(
            run_onnx(session, stored_tensor), photo["face_area"] * zoom * zoom, settings)  # fmt: skip
        stored_difference.append(abs(percent - stored_percent))
        stored_levels_differ += our_level != stored_level
    check = {
        "validation_faces": len(items),
        "largest_probability_difference": round(largest, 6),
        "largest_percent_difference": round(max(percents), 4),
        "levels_different": int(levels_differ),
        "same": largest <= SAME_PROBABILITY and max(percents) <= SAME_PERCENT and not levels_differ,
        "app_path_against_stored_crops": {
            "median_percent_difference": round(float(np.median(stored_difference)), 4),
            "largest_percent_difference": round(max(stored_difference), 4),
            "levels_different": int(stored_levels_differ),
        },
        "seconds_per_scan_median": round(float(np.median(seconds)), 3),
        "seconds_per_scan_largest": round(max(seconds), 3),
    }
    record = {"when": datetime.now().isoformat(), "file": target.name, "sha256": sha256(target),
              "size_mb": round(target.stat().st_size / 2**20, 1), "from": frozen["model"],
              "input": "photo: 1 x 3 x 512 x 512, RGB 0-1 (wrinkles.app_input)",
              "output": "wrinkles: 1 x 1 x 512 x 512, probability 0-1", "check": check}  # fmt: skip
    (models / f"{ONNX_FILE}.json").write_text(json.dumps(record, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(record, indent=1))
    if args.photo:
        image = cv2.imread(str(args.photo))
        picture, face_area = app_input(image, detector.detect(image)[0])
        percent, name = result(run_onnx(session, to_tensors(picture, picture)[0]), face_area, settings)
        print(f"{args.photo.name}: {percent:.2f}% of the face box -> {name}")
    return 0 if check["same"] else 1


if __name__ == "__main__":
    sys.exit(main())
