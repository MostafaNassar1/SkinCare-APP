r"""Put everything the GPU laptop needs for train_queue.py into ONE folder for the USB drive
(Phase 3 Step 7, 2026-12-22).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/make_gpu_package.py

Writes C:\SkinCareData\gpu_package\SkinCareData\ with the same layout as the data folder, so on the
GPU laptop it is copied INTO its data folder (merged; nothing there is deleted):
- prepared/yolo_pimples_app (runs D-H), prepared/app_faces (grader + type model);
- prepared/manifests/pimples.json WITHOUT the test photos, prepared/robustness/faces_val.json and
  the original VALIDATION photos only (the benchmark);
- the starting weights, the frozen detector settings and the current type model.
The test photos and their labels never leave this laptop (frozen for the final test, Step 7.7).
PACKAGE.json lists every file with its size and the SHA-256 of the weights.
"""

import hashlib
import json
import shutil
import sys
from pathlib import Path

from skincare_ml import config

FOLDERS = ("prepared/yolo_pimples_app", "prepared/app_faces")
FILES = (
    "prepared/robustness/faces_val.json",
    "models/yolo_pimples_final.pt",  # run D starts from it; the benchmark's baseline C
    "models/yolo11m.pt",
    "models/yolo26s.pt",
    "models/yolo26m.pt",
    "models/pimple_detector_settings.json",
    "models/lesion_type_model.pt",  # the type model's starting point and baseline
    "models/torch_hub/checkpoints/efficientnet_b0_rwightman-7f5810bc.pth",
    "models/torch_hub/checkpoints/efficientnet_b3_rwightman-b3899882.pth",
    "models/torch_hub/checkpoints/mobilenet_v3_large-5c1a4163.pth",
)
KEPT_SPLITS = ("train", "val")


def sha256(file: Path) -> str:
    digest = hashlib.sha256()
    with open(file, "rb") as handle:
        for block in iter(lambda: handle.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def package_manifest(manifest: dict) -> dict:
    """The manifest without any test photo (and without the per-group summary that names them)."""
    kept = [image for image in manifest["images"] if image["split"] in KEPT_SPLITS]
    return {"seed": manifest.get("seed"), "note": "test photos removed for the GPU laptop",
            "images": kept}  # fmt: skip


def build(data: Path, target: Path) -> dict:
    if target.exists():
        raise FileExistsError(f"{target} already exists; delete it to build the package again")
    listing = {}
    for folder in FOLDERS:
        shutil.copytree(data / folder, target / folder)
        files = [f for f in (target / folder).rglob("*") if f.is_file()]
        listing[folder] = {"files": len(files), "bytes": sum(f.stat().st_size for f in files)}
    for name in FILES:
        source = data / name
        if not source.is_file():
            raise FileNotFoundError(source)
        (target / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target / name)
        listing[name] = {"bytes": source.stat().st_size}
        if source.suffix in (".pt", ".pth"):
            listing[name]["sha256"] = sha256(source)
    manifest = json.loads((data / "prepared/manifests/pimples.json").read_text(encoding="utf-8"))
    reduced = package_manifest(manifest)
    (target / "prepared/manifests").mkdir(parents=True, exist_ok=True)
    (target / "prepared/manifests/pimples.json").write_text(json.dumps(reduced) + "\n", encoding="utf-8")
    listing["prepared/manifests/pimples.json"] = {"photos": len(reduced["images"])}
    val_photos = [image["file"] for image in reduced["images"] if image["split"] == "val"]
    for file in val_photos:
        (target / "sources" / file).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(data / "sources" / file, target / "sources" / file)
    listing["sources (validation photos)"] = {"files": len(val_photos)}
    total = sum(f.stat().st_size for f in target.rglob("*") if f.is_file())
    summary = {"total_bytes": total, "contents": listing}
    (target / "PACKAGE.json").write_text(json.dumps(summary, indent=1) + "\n", encoding="utf-8")
    return summary


def main() -> int:
    data = config.data_dir()
    target = data / "gpu_package" / "SkinCareData"
    summary = build(data, target)
    print(json.dumps(summary["contents"], indent=1))
    print(f"{summary['total_bytes'] / 1e9:.2f} GB -> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
