r"""Save every train / val face at the app's scale for the severity grader and the type model
(Phase 3 Step 7.4/7.5; see skincare_ml/app_faces.py).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/build_app_faces.py

Reads the manifest, the original ACNE04 photos and YuNet's faces (cached by build_app_scale_data.py
in prepared/robustness/faces_trainval.json); writes C:\SkinCareData\prepared\app_faces\.
"""

import json
import sys
import time

from skincare_ml import config
from skincare_ml.app_faces import SPLITS, export_app_faces
from skincare_ml.app_scale import faces_of
from skincare_ml.lesion_types import labelled_examples

sys.path.insert(0, str(config.REPO_ROOT / "ml" / "scripts"))
from train_type_model import all_rounds  # noqa: E402  (the same label rounds as the type model)

YUNET = "face_detection_yunet_2023mar.onnx"


def main() -> int:
    started = time.time()
    prepared = config.prepared_dir()
    manifest = json.loads((prepared / "manifests" / "pimples.json").read_text(encoding="utf-8"))
    sources = config.data_dir() / "sources"
    photos = [i for i in manifest["images"] if i["split"] in SPLITS]
    faces = faces_of(photos, sources, prepared / "robustness" / "faces_trainval.json",
                     config.kit_dir() / "models" / YUNET)  # fmt: skip
    examples = labelled_examples(*all_rounds(prepared / "lesion_types"))
    counts = export_app_faces(manifest, faces, sources, prepared / "app_faces", examples)
    print(json.dumps(counts, indent=1))
    print(f"Done in {(time.time() - started) / 60:.1f} min -> {prepared / 'app_faces'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
