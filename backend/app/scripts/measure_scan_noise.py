r"""How much a scan changes when only the PHOTO changes (Phase 3 Step 5.5, for the progress texts).

    cd backend; .venv\Scripts\activate
    python -m app.scripts.measure_scan_noise [--data C:\SkinCareData]

VALIDATION faces only. Each face is scanned as it is and as changed copies: darker, brighter, a
little soft, recompressed, smaller, moved, tilted by 3 degrees. It is the same skin, so every difference
is noise. Real retakes also change the pose and the light's direction: the real noise is larger.
Written to prepared/server_check/scan_noise.json.
"""

import argparse
import json
import sys
from pathlib import Path

import cv2
import numpy as np

from app.scripts.measure_photo_checks import Bench
from app.services import scan_rules
from app.services.skin_ai import photo_checks


def light(photo: np.ndarray, factor: float) -> np.ndarray:
    return np.clip(photo.astype(np.float32) * factor, 0, 255).astype(np.uint8)


def recompressed(photo: np.ndarray) -> np.ndarray:
    return cv2.imdecode(cv2.imencode(".jpg", photo, [cv2.IMWRITE_JPEG_QUALITY, 60])[1], 1)


def tilted(photo: np.ndarray) -> np.ndarray:
    height, width = photo.shape[:2]
    turn = cv2.getRotationMatrix2D((width / 2, height / 2), 3, 1)
    return cv2.warpAffine(photo, turn, (width, height), borderMode=cv2.BORDER_REPLICATE)


COPIES = {
    "darker": lambda p, f: light(p, 0.75),
    "brighter": lambda p, f: light(p, 1.2),
    "soft": lambda p, f: cv2.GaussianBlur(p, (0, 0), f.width * 0.001),
    "recompressed": lambda p, f: recompressed(p),
    "smaller": lambda p, f: cv2.resize(p, None, fx=0.85, fy=0.85, interpolation=cv2.INTER_AREA),
    "moved": lambda p, f: p[17:, 23:],
    "tilted": lambda p, f: tilted(p),
}


def scan(bench: Bench, photo: np.ndarray) -> tuple[int, float] | None:
    """(drawn spots, wrinkle percent); None without a face."""
    found = bench.ai.find_faces(photo)
    if not found:
        return None
    analysis = bench.ai.analyze(*photo_checks.shrink(photo, found[0]))
    drawn = sum(s.shown for s in scan_rules.real_spots(analysis))
    return drawn, analysis.wrinkle_percent


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Noise of a scan.")
    parser.add_argument("--data", type=Path, default=Path(r"C:\SkinCareData"))
    args = parser.parse_args(argv)
    bench = Bench(args.data)
    jobs = [("acne04", args.data / "sources" / p["file"]) for p in bench.acne[::6]]
    jobs += [("ffhq", path) for path in bench.portraits[::4]]
    rows = []
    for dataset, path in jobs:
        photo, found = bench.load(path)
        if not found:
            continue
        rows.append(
            {
                "dataset": dataset,
                "file": path.name,
                "original": scan(bench, photo),
                "copies": {n: scan(bench, make(photo, found[0])) for n, make in COPIES.items()},
            }
        )
    target = args.data / "prepared" / "server_check" / "scan_noise.json"
    target.write_text(json.dumps(rows) + "\n", encoding="utf-8")
    for dataset, column, label in (("acne04", 0, "drawn spots"), ("ffhq", 1, "wrinkle %")):
        for name in COPIES:
            pairs = [
                (r["original"][column], r["copies"][name][column])
                for r in rows
                if r["dataset"] == dataset and r["original"] and r["copies"][name]
            ]
            a, b = np.array(pairs, float).T
            print(
                f"{label} {name}: faces {len(pairs)}, mean {a.mean():.2f} -> {b.mean():.2f}, "
                f"change |50% 90% max| {np.percentile(np.abs(b - a), [50, 90, 100]).round(2)}, "
                f"relative 90% {np.percentile(np.abs(b - a) / np.maximum(a, 1), 90):.2f}"
            )
    print(f"-> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
