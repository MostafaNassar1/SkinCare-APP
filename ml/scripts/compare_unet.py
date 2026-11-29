r"""Part 4.2: two U-Nets compared on the same VALIDATION pixels (padding excluded, cutoff 0.5).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/compare_unet.py                        # v1 against v2
    python scripts/compare_unet.py --limit 5 --no-changes  # quick look

Dice alone hid a shortcut (v2 learned "clinic photo" instead of "dark patch"), so this also shows:
- the photos made phone-like, and with the colours of the other dataset;
- how much of the UNKNOWN (ignored) area of the melasma photos is painted: no loss or Dice sees it;
- brown patches added to normal faces (artificial: a hint, not a measurement on real patches).
The test split is never opened. Report: prepared/reports/unet_v2_check/comparison.json
"""

import argparse
import json
import sys

import cv2
import numpy as np
import torch

from skincare_ml import config
from skincare_ml.unet import IGNORE, UNet
from skincare_ml.unet_data import SIZE, load_index, phone_like, place, placement, to_tensors

WRINKLES, DARK = 0, 1


def load_model(path) -> UNet:
    saved = torch.load(path, map_location="cpu", weights_only=True)
    model = UNet(pretrained=False)
    model.load_state_dict(saved["state_dict"], strict=True)
    return model.eval()


def marks_of(model, photo) -> np.ndarray:
    tensor, _ = to_tensors(photo, np.zeros_like(photo))
    with torch.inference_mode():
        return torch.sigmoid(model(tensor.unsqueeze(0)))[0].numpy() >= 0.5


def dice(counts) -> float | None:
    overlap, predicted, true = counts
    return round(float(2 * overlap / (predicted + true)), 4) if predicted + true else None


def recolour(image, own, other):
    """The photo with the average colours (mean and spread in LAB) of the other dataset."""
    lab = cv2.cvtColor(image, cv2.COLOR_BGR2LAB).astype(np.float32)
    lab = (lab - own[0]) / own[1] * other[1] + other[0]
    return cv2.cvtColor(lab.clip(0, 255).astype(np.uint8), cv2.COLOR_LAB2BGR)


def with_brown_patches(photo):
    """Soft brown patches on both cheeks of a 512 px letterboxed face, and where they are."""
    blob = np.zeros((SIZE, SIZE), np.float32)
    for x in (190, 322):
        cv2.ellipse(blob, (x, 300), (38, 26), 15, 0, 360, 1, -1)
    blob = cv2.GaussianBlur(blob, (0, 0), 6)[..., None]
    tint = photo.astype(np.float32) * np.array([0.60, 0.68, 0.78], np.float32)
    return (photo * (1 - blob) + tint * blob).astype(np.uint8), blob[..., 0] > 0.5


def compare(model, photos, change) -> dict:
    counts = np.zeros((2, 3))
    normal, unknown_painted = [], []
    for number, (item, image, labels) in enumerate(photos):
        matrix = placement(image.shape[1], image.shape[0])
        photo, marks = place(change(image, item["source"], number), labels, matrix)
        visible = cv2.warpAffine(np.ones(image.shape[:2], np.uint8), matrix, (SIZE, SIZE),
                                 flags=cv2.INTER_NEAREST) > 0  # fmt: skip
        predicted = marks_of(model, photo)
        channel = WRINKLES if item["source"] == "ffhq_wrinkle" else DARK
        known = visible & (marks[..., channel] != IGNORE)
        true = marks[..., channel] == 1
        counts[channel] += [(predicted[channel] & true & known).sum(),
                            (predicted[channel] & known).sum(), (true & known).sum()]  # fmt: skip
        if channel == WRINKLES:
            normal.append(predicted[DARK][visible].mean() * 100)
        elif (unknown := visible & (marks[..., DARK] == IGNORE)).any():
            unknown_painted.append(predicted[DARK][unknown].mean() * 100)
    return {"wrinkles_dice": dice(counts[WRINKLES]), "dark_dice": dice(counts[DARK]),
            "dark_on_normal_faces_median_pct": round(float(np.median(normal)), 2),
            "dark_on_unknown_melasma_area_median_pct":
                round(float(np.median(unknown_painted)), 1)}  # fmt: skip


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compare U-Nets on the validation photos.")
    parser.add_argument("--models", nargs="+", default=["unet_v1_state.pt", "unet_v2_state.pt"])
    parser.add_argument("--limit", type=int, help="photos per source")
    parser.add_argument("--no-changes", action="store_true", help="only the photos as they are")
    args = parser.parse_args(argv)
    torch.set_num_threads(4)

    folder = config.prepared_dir() / "unet_data_v2"
    photos, seen = [], {"ffhq_wrinkle": 0, "memi_ds": 0}
    for item in (i for i in load_index(folder) if i["split"] == "val"):
        seen[item["source"]] += 1
        if args.limit is None or seen[item["source"]] <= args.limit:
            photos.append((item, cv2.imread(str(folder / item["image"])),
                           cv2.imread(str(folder / item["labels"]))))  # fmt: skip
    colours = {}
    for source in seen:
        pixels = np.concatenate([cv2.cvtColor(image, cv2.COLOR_BGR2LAB).reshape(-1, 3)[::50]
                                 for item, image, _ in photos
                                 if item["source"] == source]).astype(np.float32)  # fmt: skip
        colours[source] = (pixels.mean(0), pixels.std(0))
    other = {"ffhq_wrinkle": "memi_ds", "memi_ds": "ffhq_wrinkle"}
    changes = {"as is": lambda image, source, n: image}
    if not args.no_changes:
        changes["phone-like"] = lambda image, source, n: phone_like(image, np.random.default_rng(n))
        changes["other dataset's colours"] = lambda image, source, n: recolour(
            image, colours[source], colours[other[source]])  # fmt: skip

    report = {}
    for name in args.models:
        model = load_model(config.data_dir() / "models" / name)
        report[name] = {label: compare(model, photos, f) for label, f in changes.items()}
        found = []
        for _, image, _ in [p for p in photos if p[0]["source"] == "ffhq_wrinkle"][:30]:
            photo, _ = place(image, np.zeros_like(image), placement(image.shape[1], image.shape[0]))
            patched, where = with_brown_patches(photo)
            found.append(marks_of(model, patched)[DARK][where].mean() * 100)
        report[name]["added brown patches found (median %)"] = round(float(np.median(found)), 1)
        print(name, json.dumps(report[name], indent=1), flush=True)
    if args.limit is None:
        out = config.prepared_dir() / "reports" / "unet_v2_check"
        out.mkdir(parents=True, exist_ok=True)
        (out / "comparison.json").write_text(json.dumps(report, indent=1) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
