r"""Part 5.2: export the lesion-type model to ONNX for the server and prove it gives the same answers.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/export_type_onnx.py

Writes C:\SkinCareData\models\lesion_type_final.onnx (N x 3 x 96 x 96, RGB 0-1 -> N x 3 probabilities
of whitehead / papule / pustule; the ImageNet normalisation and the softmax are inside) and
lesion_type_final.onnx.json. The check uses the labelled VALIDATION close-ups (never the test).
"""

import argparse
import hashlib
import json
import sys
from datetime import datetime
from pathlib import Path

import numpy as np
import onnxruntime
import torch
from torch import nn

from skincare_ml import config
from skincare_ml.lesion_types import LEARNED, labelled_examples, load_answers
from skincare_ml.type_model import IMAGENET_MEAN, IMAGENET_STD, build_model, load_close_ups, predict

WEIGHTS = "lesion_type_model.pt"
ONNX_FILE = "lesion_type_final.onnx"
SAME_PROBABILITY = 0.001


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


class TypeForServer(nn.Module):
    """RGB 0-1 in, probabilities out."""

    def __init__(self, model: nn.Module):
        super().__init__()
        self.model = model
        self.register_buffer("mean", torch.tensor(IMAGENET_MEAN).view(1, 3, 1, 1))
        self.register_buffer("std", torch.tensor(IMAGENET_STD).view(1, 3, 1, 1))

    def forward(self, x):
        return torch.softmax(self.model((x - self.mean) / self.std), dim=1)


def export(model: nn.Module, target: Path, size: int) -> None:
    torch.onnx.export(model.eval(), (torch.zeros(2, 3, size, size),), str(target), opset_version=17,
                      input_names=["close_ups"], output_names=["types"], dynamo=False,
                      dynamic_axes={"close_ups": {0: "n"}, "types": {0: "n"}})  # fmt: skip


def as_array(images) -> np.ndarray:
    return np.stack([np.asarray(i, np.float32).transpose(2, 0, 1) / 255 for i in images])


def validation_close_ups(folder: Path) -> list[dict]:
    queues = [json.loads(f.read_text(encoding="utf-8"))["items"]
              for f in sorted(folder.glob("round*_queue.json"))]  # fmt: skip
    answers: dict[str, str] = {}
    for file in sorted(folder.glob("round*_answers.jsonl")):
        answers |= load_answers(file)
    return [e for e in labelled_examples(queues, answers) if e["split"] == "val"]


def main(argv: list[str] | None = None) -> int:
    argparse.ArgumentParser(description="Export the lesion-type model to ONNX.").parse_args(argv)
    models = config.data_dir() / "models"
    checkpoint = torch.load(models / WEIGHTS, map_location="cpu", weights_only=False)  # our own file
    model = build_model(pretrained=False, architecture=checkpoint["architecture"])
    model.load_state_dict(checkpoint["state_dict"])
    model.eval()
    target = models / ONNX_FILE
    export(TypeForServer(model), target, checkpoint["size"])

    items = validation_close_ups(config.prepared_dir() / "lesion_types")
    images = load_close_ups(items, config.data_dir() / "sources", size=checkpoint["size"])
    theirs = predict(model, images)
    session = onnxruntime.InferenceSession(str(target), providers=["CPUExecutionProvider"])
    ours = session.run(None, {"close_ups": as_array(images)})[0]
    largest = float(np.abs(ours - theirs).max())
    different = int((ours.argmax(1) != theirs.argmax(1)).sum())
    check = {"validation_close_ups": len(items), "largest_probability_difference": round(largest, 6),
             "types_different": different,
             "same": len(items) > 0 and largest <= SAME_PROBABILITY and different == 0}  # fmt: skip
    record = {"when": datetime.now().isoformat(), "file": target.name, "sha256": sha256(target),
              "from": {"file": WEIGHTS, "sha256": sha256(models / WEIGHTS),
                       "architecture": checkpoint["architecture"]},
              "size": checkpoint["size"], "classes": list(LEARNED), "check": check}  # fmt: skip
    (models / f"{ONNX_FILE}.json").write_text(json.dumps(record, indent=1) + "\n", encoding="utf-8")
    print(json.dumps(record, indent=1))
    return 0 if check["same"] else 1


if __name__ == "__main__":
    sys.exit(main())
