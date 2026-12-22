r"""Train the severity grader (Phase 3 Step 7.4; see skincare_ml/severity_grader.py) on the GPU laptop.

    cd ml; .venv\Scripts\activate; $env:PYTHONPATH = "."
    python scripts/train_severity_grader.py --variant b0
    python scripts/train_severity_grader.py --variant b3
    python scripts/train_severity_grader.py --variant b0 --smoke    # tiny CPU check of the pipeline

Reads C:\SkinCareData\prepared\app_faces (scripts/build_app_faces.py). Writes
C:\SkinCareData\models\severity_grader_<variant>.pt and
prepared/severity_grader/report_<variant>.json (every epoch's validation scores and the best epoch's
probabilities of every validation face, clean and damaged, for choosing the combination with the
pimple count later). Two sizes only (decided 2026-12-22), the better one chosen on VALIDATION.
Test photos are not in app_faces: the final test (Step 7.7) is separate.
"""

import argparse
import json
import random
import sys
import time

import numpy as np
import torch
from torch.utils.data import DataLoader, Dataset

from skincare_ml import config
from skincare_ml.app_faces import load_faces, read_face
from skincare_ml.grading import LEVELS
from skincare_ml.severity_grader import (
    Grader,
    class_weights,
    cosine_lr,
    grader_view,
    level_index,
    loss_of,
    scores,
    soft_target,
    to_tensor,
)

SEED = 2026
# variant -> (network, input size px, batch, epochs, lr)
VARIANTS = {"b0": ("b0", 512, 16, 40, 4e-4), "b3": ("b3", 512, 12, 40, 3e-4)}
SMOKE = {"size": 128, "batch": 4, "epochs": 1, "train": 8, "val": 4}
DAMAGED_VIEWS = 2  # fixed damaged views of every validation face


def damaged_seed(stem: str, view: int) -> int:
    return SEED * 1_000_003 + sum(ord(c) * 31**i for i, c in enumerate(stem)) % 1_000_000 + view


class TrainFaces(Dataset):
    """A new random view of every training face each time it is read (DataLoader workers)."""

    def __init__(self, folder, faces: dict, stems: list[str], size: int):
        self.folder, self.faces, self.stems, self.size = folder, faces, stems, size

    def __len__(self) -> int:
        return len(self.stems)

    def __getitem__(self, index: int):
        stem = self.stems[index]
        meta = self.faces[stem]
        rng = random.Random(int(torch.randint(0, 2**62, (1,)).item()))
        view = grader_view(read_face(self.folder, stem, meta), meta["face_width"], self.size, rng, True)
        level = level_index(meta["expert_grade"])
        count = meta["lesion_count"]
        return (to_tensor(view), torch.from_numpy(soft_target(level)), level,
                float("nan") if count is None else float(count))  # fmt: skip


def validation_views(folder, faces: dict, stems: list[str], size: int):
    """(clean views, damaged views, damaged owners): the same pictures every epoch (uint8, small)."""
    clean, damaged, owners = [], [], []
    for index, stem in enumerate(stems):
        meta = faces[stem]
        face = read_face(folder, stem, meta)
        clean.append(grader_view(face, meta["face_width"], size, None, False))
        for view in range(DAMAGED_VIEWS):
            rng = random.Random(damaged_seed(stem, view))
            damaged.append(grader_view(face, meta["face_width"], size, rng, True))
            owners.append(index)
    return clean, damaged, owners


@torch.no_grad()
def probabilities(model, views: list[np.ndarray], device, batch: int = 32) -> np.ndarray:
    model.eval()
    rows = []
    for start in range(0, len(views), batch):
        x = torch.stack([to_tensor(v) for v in views[start : start + batch]]).to(device)
        with torch.autocast(device.type, enabled=device.type == "cuda"):
            levels, _ = model(x)
        rows.append(torch.softmax(levels.float(), dim=1).cpu().numpy())
    return np.concatenate(rows)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Train the severity grader.")
    parser.add_argument("--variant", choices=VARIANTS, default="b0")
    parser.add_argument("--smoke", action="store_true", help="tiny CPU run to test the pipeline")
    parser.add_argument("--workers", type=int, default=2, help="helper processes reading faces")
    args = parser.parse_args(argv)
    architecture, size, batch, epochs, lr = VARIANTS[args.variant]
    device = torch.device("cuda" if torch.cuda.is_available() and not args.smoke else "cpu")
    torch.hub.set_dir(str(config.data_dir() / "models" / "torch_hub"))  # the copied ImageNet weights
    random.seed(SEED)
    np.random.seed(SEED)
    torch.manual_seed(SEED)

    folder = config.prepared_dir() / "app_faces"
    faces = load_faces(folder)
    train = sorted(s for s, m in faces.items() if m["split"] == "train")
    val = sorted(s for s, m in faces.items() if m["split"] == "val")
    if args.smoke:
        size, batch, epochs = SMOKE["size"], SMOKE["batch"], SMOKE["epochs"]
        train, val = train[:: len(train) // SMOKE["train"]][: SMOKE["train"]], val[: SMOKE["val"]]
    print(f"Severity grader {args.variant} (EfficientNet-{architecture}, {size} px, {device}): "
          f"{len(train)} training and {len(val)} validation faces", flush=True)  # fmt: skip

    started = time.time()
    train_levels = [level_index(faces[s]["expert_grade"]) for s in train]
    val_levels = [level_index(faces[s]["expert_grade"]) for s in val]
    weights = torch.tensor(class_weights(train_levels))
    loader = DataLoader(TrainFaces(folder, faces, train, size), batch_size=batch, shuffle=True,
                        num_workers=args.workers, drop_last=len(train) > batch,
                        persistent_workers=args.workers > 0)  # fmt: skip
    clean_x, damaged_x, owners = validation_views(folder, faces, val, size)
    damaged_levels = [val_levels[i] for i in owners]

    model = Grader(architecture).to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=lr, weight_decay=1e-4)
    scaler = torch.amp.GradScaler(enabled=device.type == "cuda")
    total_steps, warmup = epochs * len(loader), len(loader)
    step, history, best, best_state, best_probs = 0, [], -1.0, None, None
    for epoch in range(1, epochs + 1):
        model.train()
        running = 0.0
        for x, target, level, count in loader:
            for group in optimizer.param_groups:
                group["lr"] = cosine_lr(step, total_steps, warmup, lr)
            x, target, count = x.to(device), target.to(device), count.float().to(device)
            weight = weights.to(device)[level.to(device)]
            optimizer.zero_grad(set_to_none=True)
            with torch.autocast(device.type, enabled=device.type == "cuda"):
                levels, counts = model(x)
            loss = loss_of(levels, counts, target, weight, count)
            scaler.scale(loss).backward()
            scaler.step(optimizer)
            scaler.update()
            running += loss.item() * len(x)
            step += 1
        clean_p = probabilities(model, clean_x, device)
        damaged_p = probabilities(model, damaged_x, device)
        clean_s, damaged_s = scores(val_levels, clean_p), scores(damaged_levels, damaged_p)
        choice = (clean_s["agreement"] + damaged_s["agreement"]) / 2
        history.append({"epoch": epoch, "loss": round(running / max(len(loader.dataset), 1), 4),
                        "clean": clean_s, "damaged": damaged_s, "choice": round(choice, 4)})  # fmt: skip
        print(f"epoch {epoch}/{epochs}: loss {history[-1]['loss']:.3f} | clean agreement "
              f"{clean_s['agreement']:.1%} (balanced {clean_s['balanced_accuracy']:.1%}) | damaged "
              f"{damaged_s['agreement']:.1%} | {(time.time() - started) / 60:.0f} min", flush=True)  # fmt: skip
        if choice > best:
            best = choice
            best_state = {k: v.detach().cpu().clone() for k, v in model.state_dict().items()}
            best_probs = {"clean": clean_p.round(4).tolist(), "damaged": damaged_p.round(4).tolist()}

    name = f"severity_grader_{args.variant}" + ("_smoke" if args.smoke else "")
    models = config.data_dir() / "models"
    models.mkdir(parents=True, exist_ok=True)
    torch.save({"state_dict": best_state, "architecture": architecture, "size": size,
                "levels": LEVELS, "seed": SEED}, models / f"{name}.pt")  # fmt: skip
    best_epoch = max(history, key=lambda h: h["choice"])
    report = {
        "variant": args.variant, "network": f"EfficientNet-{architecture}, ImageNet, fine-tuned",
        "size": size, "batch": batch, "epochs": epochs, "lr": lr, "seed": SEED,
        "device": str(device), "train_faces": len(train), "val_faces": len(val),
        "best_epoch": best_epoch, "history": history,
        "validation_probabilities": {"stems": val, "levels": LEVELS,
                                     "damaged_views": DAMAGED_VIEWS, **best_probs},
        "minutes": round((time.time() - started) / 60, 1),
        "test": "not evaluated: the final test is Step 7.7",
    }  # fmt: skip
    out = config.prepared_dir() / "severity_grader"
    out.mkdir(parents=True, exist_ok=True)
    (out / f"report_{args.variant}{'_smoke' if args.smoke else ''}.json").write_text(
        json.dumps(report, indent=1) + "\n", encoding="utf-8")
    print(f"Best epoch {best_epoch['epoch']}: clean {best_epoch['clean']['agreement']:.1%}, damaged "
          f"{best_epoch['damaged']['agreement']:.1%} -> {models / (name + '.pt')} "
          f"({report['minutes']} min)")  # fmt: skip
    return 0


if __name__ == "__main__":
    sys.exit(main())
