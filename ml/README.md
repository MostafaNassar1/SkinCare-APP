# ml/ — AI models of SkinCare-APP (Phase 3)

Three models are trained on public datasets and run on the server as ONNX files
(`backend/app/services/skin_ai/`, files made by `scripts/build_server_models.py`):

| Model | Finds | Result |
|---|---|---|
| YOLO11s pimple detector (1,024 px tiles) | pimples | dots; acne level from the number of spots (limits learned on the expert grades) |
| MobileNetV3-large lesion types | whitehead / papule / pustule of each spot | whiteheads and pustules, only when sure |
| U-Net (512 px) | wrinkles | lines; level from the % of the face covered |

The face is found first with YuNet (pretrained, MIT licence, not trained by us). Dark spots (tried
with the U-Net and rejected), oiliness, dryness and redness come from the skin quiz, not from the
photo. Datasets, licences and every measurement: [DATASETS.md](DATASETS.md).

## Where things live

| What | Where | In Git? |
|---|---|---|
| Our code, tests, docs | `ml/` | yes |
| Downloaded datasets, labelling app, its database | `C:\SkinCareData\starter_kit\` (copy of the research kit) | **never** |
| Our prepared data (face crops, YOLO / U-Net formats, splits) | `C:\SkinCareData\prepared\` | **never** |

The data folder is outside OneDrive so face photos are not synced to the cloud. Set the environment
variable `SKINCARE_DATA_DIR` to use another folder (e.g. on the GPU laptop); a folder inside the
repository is refused.

## Setup (development laptop, Windows)

```powershell
cd ml
py -3.12 -m venv .venv
.venv\Scripts\activate
python -m pip install -r requirements.txt
pytest
```

Training packages (PyTorch, Ultralytics) are used for training only, partly on a GPU laptop.

## Face detection rule (YuNet)

YuNet finds faces on a **~640 px copy** of the photo; the crop is then taken from the **full-resolution
original** (small lesions need the detail). On full-size 3,000-5,000 px photos YuNet finds no face, and
with OpenCV 5.0 it found none at all, so OpenCV 4 is pinned (tested 2026-10-25).
