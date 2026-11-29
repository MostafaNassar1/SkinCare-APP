r"""Part 4.3: the ONE-TIME final test of the wrinkle model on the FFHQ-Wrinkle test photos.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/final_test_wrinkles.py

Uses only the frozen wrinkle_settings.json and checks the weights and the data against it. Nothing
is tuned here and it refuses to run a second time. Dark patches are not tested: they are no longer
taken from the photo. Result: prepared/unet_evaluations/final_test_wrinkles_<time>.json
"""

import argparse
import json
import sys
from datetime import datetime

import torch
from freeze_wrinkle_settings import SETTINGS, evaluate, load_model, load_photos, sha256

from skincare_ml import config


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="One-time final test of the wrinkle model.")
    parser.parse_args(argv)
    models = config.data_dir() / "models"
    if not (models / SETTINGS).exists():
        parser.error("freeze the settings first (scripts/freeze_wrinkle_settings.py)")
    frozen = json.loads((models / SETTINGS).read_text(encoding="utf-8"))
    weights = models / frozen["model"]["file"]
    if sha256(weights) != frozen["model"]["sha256"]:
        parser.error(f"{weights} is not the frozen model (SHA-256 differs)")
    if sha256(config.prepared_dir() / "unet_data_v2" / "index.json") != frozen["data_index_sha256"]:
        parser.error("unet_data_v2 is not the data the settings were frozen with")
    out = config.prepared_dir() / "unet_evaluations"
    if list(out.glob("final_test_wrinkles_*.json")):
        parser.error("the final test has already been run: its result stands")

    torch.set_num_threads(4)
    print("FINAL TEST: the test photos are scored once, with the frozen settings", flush=True)
    report = evaluate(load_model(weights), load_photos("test"), frozen["settings"])
    out.mkdir(parents=True, exist_ok=True)
    target = out / f"final_test_wrinkles_{datetime.now():%Y%m%d_%H%M%S}.json"
    target.write_text(json.dumps({"when": datetime.now().isoformat(), "model": frozen["model"],
                                  "settings": frozen["settings"], "test": report}, indent=1) + "\n",
                      encoding="utf-8")  # fmt: skip
    print(json.dumps(report, indent=1), f"\n-> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
