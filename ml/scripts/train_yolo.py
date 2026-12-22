r"""Train the pimple finder (Ultralytics YOLO11): v1, then the fine-tuning runs A, B and C.

On the GPU laptop (see ml/TRAINING_GPU.md):
    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/train_yolo.py --run A --epoch-confidence
    python scripts/train_yolo.py --run B --epoch-confidence
    python scripts/train_yolo.py --run C --epoch-confidence
    python scripts/train_yolo.py --run D --epoch-confidence   # Phase 3 Step 7.2
    python scripts/train_yolo.py --run E --epoch-confidence   # Phase 3 Step 7.3 (also F, G, H)
    python scripts/train_queue.py                             # D-H + grader + type model + benchmark
Here, only to prove a run's pipeline works (a few images, one epoch, CPU; not a usable model):
    python scripts/train_yolo.py --run B --smoke

Runs (each one change, chosen later on VALIDATION only; decided 2026-11-06):
- v1  (done 2026-11-05 on an RTX 5070 Laptop, 8 GB): yolo11s from the COCO-pretrained weights,
  whole photos shrunk to 1,280 px, automatic batch (it fell back to 1), AdamW lr 0.0025, 150 epochs.
  Validation mAP50 0.506, test 0.497 (recall 0.45): half the pimples are under 16 px at 1,280.
- A: continue from v1 with a FIXED batch of 4 (batch 1 weakens the normalisation layers), lower lr.
- B: continue from v1 on TILES of the full-resolution photos (1,024 px pieces, pimples at their real
  size of ~30-40 px instead of ~16): the strongest known fix for tiny objects.
- C: as B, plus "phone-like" copies of every training tile (blur, shrink, JPEG, brightness), so the
  model also learns selfie-quality pimples.
- D (Phase 3 Step 7.2, 2026-12-22): continue from C (the app's model) on faces at the APP's scale
  (YuNet crop, face drawn between 400 and ~1,050 px each time, 1,024 px windows) with FRESH random
  damage on every read (out of focus, shaking, noise / low light, exposure, JPEG); see
  skincare_ml/app_scale.py. Dataset: scripts/build_app_scale_data.py. Ultralytics' own random
  zoom is reduced (scale 0.25) because the face size is already drawn. A checkpoint every 10
  epochs, so the robustness benchmark (validation) can compare epochs, not only Ultralytics' best.
- E, F, G, H (Phase 3 Step 7.3, 2026-12-22): other networks on the SAME app-scale data and damage,
  each from its COCO-pretrained weights (none has a pimple model to start from): E = YOLO11m (bigger),
  F = YOLO26s (newer design, same size as C), G = YOLO26m (newer and bigger), H = YOLO26s with an
  extra stride-4 output (Ultralytics' yolo26-p2.yaml) made for tiny objects (C finds only 33% of the
  pimples under 20 px). Every face is read 3 times per epoch (`repeats`), each time anew: 50 epochs =
  ~107,000 views (D: 120 x ~715 = ~86,000, on top of everything C learned). All five are compared
  with the robustness benchmark (validation) on accuracy AND server time; YOLO26 removes duplicate
  boxes inside the network, so choosing one means updating backend/app/services/skin_ai.
Shared settings (decided 2026-11-03): no hue shift and a gentler saturation change (the colour of a
spot is information), no upside-down flips, fixed seed. Runs are saved in
C:\SkinCareData\prepared\yolo_runs\ (never in the repository); weights in C:\SkinCareData\models.
If a run stops with "CUDA out of memory", rerun it with --batch 2.
"""

import argparse
import math
import os
import sys

from skincare_ml import config

SHARED = {
    "seed": 2026,
    "deterministic": True,
    "hsv_h": 0.0,
    "hsv_s": 0.3,
    "hsv_v": 0.3,
    "fliplr": 0.5,
    "flipud": 0.0,
    "degrees": 0.0,
    "plots": True,
    # Windows worker processes duplicate Python/PyTorch memory: 8 workers exhausted the 16 GB of
    # the GPU laptop during run A (2026-11-15); 0 workers and no image cache fixed it
    "workers": 0,
    "cache": False,
}
FINE_TUNE = {"epochs": 60, "patience": 20, "lr0": 0.001, "warmup_epochs": 1.0, "batch": 4}
# tiles: 11,403 training tiles (22,806 with the phone copies) instead of 818 photos, so one epoch
# shows the model ~9x (C: ~18x) more pimples: far fewer epochs are needed (2026-11-06)
TILE_TUNE = FINE_TUNE | {"epochs": 20, "patience": 8, "close_mosaic": 5, "imgsz": 1024}
# D: ~700 training faces, each one view per epoch (fresh size + damage), so more epochs than C
APP_TUNE = FINE_TUNE | {"epochs": 120, "patience": 30, "close_mosaic": 10, "imgsz": 1024,
                        "scale": 0.25, "save_period": 10}  # fmt: skip
# E-H: from general (COCO) weights, so a higher lr, a longer warm-up and the faces read 3x per epoch
SCRATCH_APP = APP_TUNE | {"epochs": 50, "patience": 15, "lr0": 0.002, "warmup_epochs": 3.0,
                          "save_period": 5}  # fmt: skip
# run -> (dataset folder, starting weights in C:\SkinCareData\models, phone copies, settings)
RUNS = {
    "v1": ("yolo_pimples", "yolo11s.pt", False,
           {"imgsz": 1280, "epochs": 150, "patience": 25, "batch": -1, "lr0": 0.0025}),
    "A": ("yolo_pimples", "yolo_pimples_v1.pt", False, FINE_TUNE | {"imgsz": 1280}),
    "B": ("yolo_pimples_tiles", "yolo_pimples_v1.pt", False, TILE_TUNE),
    "C": ("yolo_pimples_tiles", "yolo_pimples_v1.pt", True, TILE_TUNE),
    "D": ("yolo_pimples_app", "yolo_pimples_final.pt", False, APP_TUNE),
    "E": ("yolo_pimples_app", "yolo11m.pt", False, SCRATCH_APP),
    "F": ("yolo_pimples_app", "yolo26s.pt", False, SCRATCH_APP),
    "G": ("yolo_pimples_app", "yolo26m.pt", False, SCRATCH_APP),
    "H": ("yolo_pimples_app", "yolo26s.pt", False, SCRATCH_APP),
}  # fmt: skip
# runs trained on the app-scale faces (skincare_ml/app_scale.py) -> views of every face per epoch
APP_RUNS = {"D": 1, "E": 3, "F": 3, "G": 3, "H": 3}
# runs whose network is built from an Ultralytics config, the starting weights loaded into it
# (layers that match are copied; H's extra small-object layers start fresh)
MODEL_CONFIGS = {"H": "yolo26s-p2.yaml"}
# app runs read and damage every face; 2 helper processes keep the GPU busy (8 exhausted the GPU
# laptop's 16 GB in run A, 2026-11-15; --workers 0 if memory runs short)
APP_WORKERS = 2
SMOKE = {"epochs": 1, "batch": 2, "fraction": 0.01, "device": "cpu", "workers": 0, "plots": False,
         "imgsz": 640, "val": False}  # fmt: skip  (validation was proven by v1's smoke run)


def data_yaml(dataset_name: str, phone_copies: bool = False) -> str:
    """data.yaml pointing at THIS computer's dataset folder (the GPU laptop's may differ)."""
    dataset = config.prepared_dir() / dataset_name
    if not (dataset / "images" / "train").exists():
        raise FileNotFoundError(f"{dataset} not found: export it first (see TRAINING_GPU.md)")
    train = "images/train"
    if phone_copies:
        if not (dataset / "images" / "train_phone").exists():
            raise FileNotFoundError(f"{dataset}/images/train_phone not found: export the copies")
        train = "\n  - images/train\n  - images/train_phone"  # both folders
    target = dataset / ("data_here_phone.yaml" if phone_copies else "data_here.yaml")
    target.write_text(
        f"path: {dataset.as_posix()}\ntrain: {train}\nval: images/val\n"
        "names:\n  0: pimple\n",
        encoding="utf-8",
    )
    return str(target)


def starting_weights(name: str):
    """Starting weights, kept in C:/SkinCareData/models (Ultralytics downloads them into the
    current folder, which would be inside the repository)."""
    folder = config.data_dir() / "models"
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / name
    if not target.exists():
        if not name.startswith(("yolo11", "yolo26")):
            raise FileNotFoundError(f"{target} not found (copy it there first)")
        from ultralytics.utils.downloads import attempt_download_asset

        here = os.getcwd()
        os.chdir(folder)  # the download lands in the current folder
        try:
            attempt_download_asset(name)
        finally:
            os.chdir(here)
    return target


def run_settings(run: str, smoke: bool = False, batch: int | None = None,
                 lr: float | None = None, workers: int | None = None) -> dict:  # fmt: skip
    """Every setting of a run, as passed to Ultralytics."""
    settings = SHARED | RUNS[run][3]
    if run in APP_RUNS:
        settings["workers"] = APP_WORKERS
    if workers is not None:
        settings["workers"] = workers
    # explicit AdamW so the requested lr is applied (Ultralytics' automatic choice ignores lr0);
    # momentum and bias warmup as its automatic AdamW (as used for v1 on 2026-11-05)
    settings |= {"optimizer": "AdamW", "momentum": 0.9, "warmup_bias_lr": 0.0}
    if lr is not None:
        settings["lr0"] = lr
    if batch is not None:
        settings["batch"] = batch
    if smoke:
        settings |= SMOKE
    return settings


def print_epoch_confidence(trainer) -> None:
    """One summary per saved epoch, with the confidence cutoff of the best validation F1
    (added on the GPU laptop, 2026-11-05)."""
    from ultralytics.utils.metrics import smooth

    box = trainer.validator.metrics.box
    f1_curve = getattr(box, "f1_curve", None)
    confidence = "n/a"
    if f1_curve is not None and f1_curve.size and f1_curve.max() > 0:
        # the smoothed F1 peak Ultralytics uses to report precision and recall
        best_index = smooth(f1_curve.mean(axis=0), 0.1).argmax()
        confidence = f"{box.px[best_index]:.3f}"
    losses = trainer.label_loss_items(trainer.tloss)
    # YOLO26 has no DFL loss: print whichever losses the network has
    loss_text = " ".join(f"{k.removeprefix('train/')}={float(v):.3f}" for k, v in losses.items())
    summary = (
        f"Epoch {trainer.epoch + 1}/{trainer.epochs} | "
        f"lr={trainer.optimizer.param_groups[0]['lr']:.6f} | {loss_text} | "
        f"val P={box.mp:.3f} R={box.mr:.3f} mAP50={box.map50:.3f} mAP50-95={box.map:.3f} | "
        f"best-F1 confidence={confidence}"
    )
    border = "#" * len(summary)
    print(f"{border}\n{summary}\n{border}", flush=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Train the YOLO pimple finder.")
    parser.add_argument("--run", choices=RUNS, default="A")
    parser.add_argument("--smoke", action="store_true", help="tiny CPU run to test the pipeline")
    parser.add_argument("--batch", type=int,
                        help="override the run's batch (e.g. 2 if out of memory)")
    parser.add_argument("--lr", type=float, help="override the run's base learning rate (AdamW)")
    parser.add_argument("--name", default=None, help="run name (default: pimples_<run>)")
    parser.add_argument("--resume", action="store_true",
                        help="continue this run from its saved last.pt (after an interruption)")
    parser.add_argument("--workers", type=int,
                        help="override the helper processes that read images (0 = none)")
    parser.add_argument("--exist-ok", action="store_true",
                        help="reuse an existing run folder that has no checkpoint (train_queue.py)")
    parser.add_argument("--epoch-confidence", action="store_true",
                        help="only epoch summaries (with best-F1 confidence), warnings and errors")
    args = parser.parse_args(argv)
    if args.lr is not None and (not math.isfinite(args.lr) or args.lr <= 0):
        parser.error("--lr must be a finite number greater than zero")
    if args.batch is not None and args.batch < 1:
        parser.error("--batch must be at least 1")
    if args.workers is not None and args.workers < 0:
        parser.error("--workers cannot be negative")

    # never let Ultralytics pip-install missing packages at runtime: it would pull opencv-python
    # (possibly OpenCV 5, which breaks YuNet); only the pinned requirements are used
    os.environ.setdefault("YOLO_AUTOINSTALL", "false")
    if args.epoch_confidence:
        os.environ["YOLO_VERBOSE"] = "false"
    from ultralytics import YOLO  # heavy import: only when training

    if args.epoch_confidence:
        from ultralytics.utils import LOGGER

        LOGGER.setLevel("WARNING")  # also hides the batch progress bars

    dataset, weights, phone, _ = RUNS[args.run]
    run_name = args.name or (f"smoke_{args.run}" if args.smoke else f"pimples_{args.run}")
    if args.resume:  # e.g. run A after the RAM incident, run C after a Windows Update restart
        if args.smoke:
            parser.error("--resume cannot be combined with --smoke")
        checkpoint = config.prepared_dir() / "yolo_runs" / run_name / "weights" / "last.pt"
        if not checkpoint.is_file():
            parser.error(f"Resume checkpoint not found: {checkpoint}")
        model = YOLO(str(checkpoint))
    elif args.run in MODEL_CONFIGS:
        model = YOLO(MODEL_CONFIGS[args.run]).load(str(starting_weights(weights)))
    else:
        model = YOLO(str(starting_weights(weights)))
    if args.epoch_confidence:
        model.add_callback("on_model_save", print_epoch_confidence)
    extra = {}
    if args.run in APP_RUNS:  # training faces get a random app-like size and damage on every read
        from skincare_ml.app_scale import app_scale_trainer_class

        extra["trainer"] = app_scale_trainer_class(APP_RUNS[args.run])
    model.train(
        data=data_yaml(dataset, phone),
        project=str(config.prepared_dir() / "yolo_runs"),
        name=run_name,
        exist_ok=args.smoke or args.exist_ok,
        resume=args.resume,
        **run_settings(args.run, args.smoke, args.batch, args.lr, args.workers),
        **extra,
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
