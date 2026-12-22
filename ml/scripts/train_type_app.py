r"""Train the lesion-type model on app-scale, randomly damaged close-ups (Phase 3 Step 7.5; see
skincare_ml/type_app.py). GPU laptop (also runs on a CPU, slowly).

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/train_type_app.py
    python scripts/train_type_app.py --smoke      # tiny CPU check of the pipeline

Reads C:\SkinCareData\prepared\app_faces (faces + type_items.json, scripts/build_app_faces.py) and the
current model C:\SkinCareData\models\lesion_type_model.pt (scored on the same validation close-ups,
and the starting point: it already knows the types). Writes models/lesion_type_model_app.pt and
prepared/lesion_types_app/report.json. The frozen test labels are not in app_faces (Step 7.7).
"""

import argparse
import json
import random
import sys
import time

import numpy as np
import torch
from torch import nn

from skincare_ml import config
from skincare_ml.app_faces import TYPE_ITEMS_FILE, load_faces, read_face
from skincare_ml.lesion_types import LEARNED
from skincare_ml.type_app import neighbourhood, predict, type_view
from skincare_ml.type_model import SIZE, TRAIN_TRANSFORM, build_model, evaluate

SEED = 2026
EPOCHS, LR, BATCH = 30, 2e-4, 64
DAMAGED_VIEWS = 3  # fixed damaged views of every validation close-up
SMOKE = {"epochs": 1, "train": 24, "val": 12}


def item_seed(item_id: str, view: int) -> int:
    return SEED * 7919 + sum(ord(c) * 131**i for i, c in enumerate(item_id)) % 10**9 + view


def load_patches(folder, faces: dict, items: list[dict]) -> list[tuple]:
    """(neighbourhood, box, face width) of every item, opening each face once."""
    patches, by_stem = [None] * len(items), {}
    for index, item in enumerate(items):
        by_stem.setdefault(item["stem"], []).append(index)
    for stem, indexes in by_stem.items():
        face = read_face(folder, stem, faces[stem])
        width = faces[stem]["face_width"]
        for index in indexes:
            patch, box = neighbourhood(face, items[index]["box"], width)
            patches[index] = (patch, box, width)
    return patches


def validation_sets(patches: list[tuple], items: list[dict]):
    clean = [type_view(p, b, w, None, False) for p, b, w in patches]
    damaged, owners = [], []
    for index, ((patch, box, width), item) in enumerate(zip(patches, items, strict=True)):
        for view in range(DAMAGED_VIEWS):
            damaged.append(type_view(patch, box, width, random.Random(item_seed(item["id"], view)), True))
            owners.append(index)
    return clean, damaged, owners


def scored(model, clean, damaged, labels, damaged_labels, device) -> dict:
    clean_s = evaluate(labels, predict(model, clean, device))
    damaged_s = evaluate(damaged_labels, predict(model, damaged, device))
    choice = (clean_s["balanced_accuracy"] + damaged_s["balanced_accuracy"]) / 2
    return {"clean": clean_s, "damaged": damaged_s, "choice": round(choice, 4)}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Train the lesion-type model at the app's scale.")
    parser.add_argument("--smoke", action="store_true", help="tiny CPU run to test the pipeline")
    args = parser.parse_args(argv)
    device = torch.device("cuda" if torch.cuda.is_available() and not args.smoke else "cpu")
    torch.hub.set_dir(str(config.data_dir() / "models" / "torch_hub"))
    random.seed(SEED)
    np.random.seed(SEED)
    torch.manual_seed(SEED)

    folder = config.prepared_dir() / "app_faces"
    faces = load_faces(folder)
    items = json.loads((folder / TYPE_ITEMS_FILE).read_text(encoding="utf-8"))
    train = [i for i in items if i["split"] == "train"]
    val = [i for i in items if i["split"] == "val"]
    epochs = EPOCHS
    if args.smoke:
        train, val, epochs = train[: SMOKE["train"]], val[: SMOKE["val"]], SMOKE["epochs"]
    to_index = {name: index for index, name in enumerate(LEARNED)}
    train_labels = [to_index[i["label"]] for i in train]
    val_labels = [to_index[i["label"]] for i in val]
    print(f"Type model at the app's scale ({device}): {len(train)} training and {len(val)} "
          f"validation close-ups", flush=True)  # fmt: skip

    started = time.time()
    train_patches = load_patches(folder, faces, train)
    val_patches = load_patches(folder, faces, val)
    clean, damaged, owners = validation_sets(val_patches, val)
    damaged_labels = [val_labels[i] for i in owners]

    current_file = config.data_dir() / "models" / "lesion_type_model.pt"
    current = torch.load(current_file, map_location="cpu", weights_only=False)
    model = build_model(pretrained=False, architecture=current["architecture"])
    model.load_state_dict(current["state_dict"])
    model.to(device)
    baseline = scored(model, clean, damaged, val_labels, damaged_labels, device)
    print(f"current model on the same close-ups: clean {baseline['clean']['balanced_accuracy']:.1%}, "
          f"damaged {baseline['damaged']['balanced_accuracy']:.1%} (balanced accuracy)", flush=True)  # fmt: skip

    counts = np.bincount(train_labels, minlength=len(LEARNED)).astype(float)
    weights = torch.tensor(counts.sum() / (len(LEARNED) * np.maximum(counts, 1)), dtype=torch.float)
    loss_fn = nn.CrossEntropyLoss(weight=weights.to(device))
    optimizer = torch.optim.AdamW(model.parameters(), lr=LR, weight_decay=1e-4)
    scheduler = torch.optim.lr_scheduler.CosineAnnealingLR(optimizer, T_max=epochs)
    rng = random.Random(SEED)
    history, best, best_state = [], baseline["choice"], None
    for epoch in range(1, epochs + 1):
        model.train()
        order = list(range(len(train)))
        rng.shuffle(order)
        total = 0.0
        for start in range(0, len(order), BATCH):
            batch = order[start : start + BATCH]
            x = torch.stack([TRAIN_TRANSFORM(type_view(*train_patches[i], rng, True)) for i in batch])
            y = torch.tensor([train_labels[i] for i in batch])
            optimizer.zero_grad()
            loss = loss_fn(model(x.to(device)), y.to(device))
            loss.backward()
            optimizer.step()
            total += loss.item() * len(batch)
        scheduler.step()
        result = scored(model, clean, damaged, val_labels, damaged_labels, device)
        history.append({"epoch": epoch, "loss": round(total / max(len(order), 1), 4), **result})
        print(f"epoch {epoch}/{epochs}: loss {history[-1]['loss']:.3f} | balanced accuracy clean "
              f"{result['clean']['balanced_accuracy']:.1%}, damaged "
              f"{result['damaged']['balanced_accuracy']:.1%} | {(time.time() - started) / 60:.0f} min",
              flush=True)  # fmt: skip
        if result["choice"] > best:
            best = result["choice"]
            best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}

    best_epoch = max(history, key=lambda h: h["choice"]) if history else None
    improved = best_state is not None
    name = "lesion_type_model_app" + ("_smoke" if args.smoke else "")
    if improved:
        torch.save({"state_dict": best_state, "classes": LEARNED, "close_up": current["close_up"],
                    "size": SIZE, "architecture": current["architecture"], "seed": SEED,
                    "trained_on": "app-scale close-ups with random damage (Step 7.5)"},
                   config.data_dir() / "models" / f"{name}.pt")  # fmt: skip
    report = {
        "network": f"MobileNetV3-{current['architecture']}, from the current type model",
        "epochs": epochs, "lr": LR, "batch": BATCH, "seed": SEED, "device": str(device),
        "close_ups": {"train": len(train), "val": len(val), "damaged_views": DAMAGED_VIEWS},
        "current_model": baseline, "best_epoch": best_epoch, "history": history,
        "saved": improved, "minutes": round((time.time() - started) / 60, 1),
        "test": "not evaluated: the final test is Step 7.7",
    }  # fmt: skip
    out = config.prepared_dir() / "lesion_types_app"
    out.mkdir(parents=True, exist_ok=True)
    (out / f"report{'_smoke' if args.smoke else ''}.json").write_text(
        json.dumps(report, indent=1) + "\n", encoding="utf-8")
    if improved:
        print(f"Best epoch {best_epoch['epoch']}: clean {best_epoch['clean']['balanced_accuracy']:.1%}"
              f", damaged {best_epoch['damaged']['balanced_accuracy']:.1%} -> {name}.pt "
              f"({report['minutes']} min)")  # fmt: skip
    else:
        print("No epoch beat the current model on validation: nothing saved.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
