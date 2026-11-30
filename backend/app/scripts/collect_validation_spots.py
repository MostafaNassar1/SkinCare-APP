r"""Every spot the scan finds on the VALIDATION faces (never the test), for choosing the scan rules
(Phase 3 Step 5.4: too large spots, "no acne", whiteheads and pustules).

    cd backend; .venv\Scripts\activate
    python -m app.scripts.collect_validation_spots [--data C:\SkinCareData]

Each face goes through the app's own steps: face -> shrunk to 1,000 px -> models. The photo checks
are not used to refuse (clinical side views and 1,024 px portraits would be lost). Written to
prepared/server_check/validation_spots.json: ACNE04 faces with the experts' grade, number of circles
and whether each spot lies on a circle; FFHQ portraits (mostly clear skin, not graded) without.
"""

import argparse
import json
import sys
from pathlib import Path

import numpy as np

from app.scripts.measure_photo_checks import Bench
from app.services.skin_ai import photo_checks
from app.services.skin_ai.analyzer import Analysis


def spot_rows(analysis: Analysis, truth: np.ndarray) -> list[dict]:
    face, rows = analysis.face, []
    for spot in analysis.spots:
        x1, y1, x2, y2 = spot.box
        x, y = (x1 + x2) / 2, (y1 + y2) / 2
        rows.append(
            {
                "confidence": round(spot.confidence, 4),
                "shown": spot.shown,
                "type": spot.type,
                "type_confidence": round(spot.type_confidence, 4),
                "size": round(max(x2 - x1, y2 - y1) / face.width, 4),
                "x": round((x - face.x) / face.width, 3),
                "y": round((y - face.y) / face.height, 3),
                "on_circle": any(a <= x <= c and b <= y <= d for a, b, c, d in truth),
            }
        )
    return rows


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Spots of the validation faces.")
    parser.add_argument("--data", type=Path, default=Path(r"C:\SkinCareData"))
    args = parser.parse_args(argv)
    bench = Bench(args.data)
    jobs = [(args.data / "sources" / p["file"], p) for p in bench.acne]
    jobs += [(path, None) for path in bench.portraits]
    photos = []
    for path, item in jobs:
        photo, found = bench.load(path)
        if not found:
            continue
        small, face = photo_checks.shrink(photo, found[0])
        analysis = bench.ai.analyze(small, face)
        boxes = [b["box"] for b in item["boxes"]] if item else []
        truth = np.array(boxes, float).reshape(-1, 4) * (face.width / found[0].width)
        photos.append(
            {
                "file": path.name,
                "dataset": "acne04" if item else "ffhq",
                "expert_grade": item["expert_grade"].replace("very_", "") if item else None,
                "circles": len(boxes) if item else None,
                "face_width": round(found[0].width),
                "spots": spot_rows(analysis, truth),
            }
        )
        print(f"{len(photos)} {path.name}: {len(analysis.spots)} spots", flush=True)
    target = args.data / "prepared" / "server_check" / "validation_spots.json"
    target.write_text(json.dumps({"photos": photos}) + "\n", encoding="utf-8")
    print(f"-> {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
