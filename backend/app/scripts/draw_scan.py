r"""Scan photos with the real models and draw the result as a picture.

    cd backend; .venv\Scripts\activate
    python -m app.scripts.draw_scan C:\...\photo.jpg [more photos or folders]

Everything stays on this computer: nothing is uploaded and nothing is saved in the database.
Pictures go to C:\SkinCareData\prepared\reports\scan_pictures\ (change with --out).
Red = a spot the app draws; grey = seen but too unsure or too large to draw; blue = wrinkle marks.
"""

import argparse
import sys
from pathlib import Path

import cv2
import numpy as np

from app.core.config import get_settings
from app.services import scan_rules, scan_service
from app.services.skin_ai.analyzer import Analysis, get_analyzer
from app.services.skin_ai.photo_checks import CheckedPhoto, PhotoRefused

OUT = Path(r"C:\SkinCareData\prepared\reports\scan_pictures")
RED, GREY, BLUE, INK = (40, 40, 220), (150, 150, 150), (220, 120, 0), (40, 40, 40)
FONT = cv2.FONT_HERSHEY_SIMPLEX
PANEL = 640


def report(checked: CheckedPhoto, analysis: Analysis, pimple_settings: dict) -> list[str]:
    concerns = scan_rules.find_concerns(analysis, pimple_settings)
    real = scan_rules.real_spots(analysis)
    drawn = [s for s in real if s.shown]
    lines = ["RESULT"]
    for name in ("acne", "whiteheads", "pustules", "wrinkles"):
        lines.append(f"  {name}: {concerns[name].severity if name in concerns else 'none found'}")
    lines += [
        "", "SPOTS",
        f"  {len(drawn)} drawn (acne needs {scan_rules.MIN_ACNE_SPOTS})",
        f"  {len(real) - len(drawn)} too faint to draw",
        f"  {len(analysis.spots) - len(real)} too large to be a pimple",
    ]  # fmt: skip
    for i, spot in enumerate(analysis.spots, 1):
        kind = scan_rules.sure_type(spot) or "spot"
        lines.append(f"  #{i} {kind}, AI {spot.confidence:.0%} sure")
        if i == 14:
            lines.append("  ...")
            break
    m = checked.measures
    lines += [
        "", "WRINKLES",
        f"  {analysis.wrinkle_percent:.2f}% of the face",
        "  (mild from 1.0%, moderate from 2.5%)",
        "", "PHOTO",
        f"  face {m.face_width:.0f} px{', low detail' if checked.low_detail else ''}",
        f"  light {m.light:.0f}, blur {m.blur_fine:.2f} / {m.blur_coarse:.2f}",
    ]  # fmt: skip
    return lines


def draw(checked: CheckedPhoto, analysis: Analysis, settings: dict) -> np.ndarray:
    left, top, right, bottom = scan_service._kept_area(checked, settings["wrinkles"]["margins"])
    picture = checked.photo[top:bottom, left:right].copy()
    # like the app: no line below "mild"
    outlines = scan_service._wrinkle_outlines(analysis) if analysis.wrinkle_level else []
    for outline in outlines:
        points = np.round(outline - [left, top]).astype(np.int32)
        cv2.polylines(picture, [points], True, BLUE, 3, cv2.LINE_AA)
    real = {id(s) for s in scan_rules.real_spots(analysis)}
    for i, spot in enumerate(analysis.spots, 1):
        colour = RED if spot.shown and id(spot) in real else GREY
        x1, y1, x2, y2 = spot.box
        centre = (round((x1 + x2) / 2 - left), round((y1 + y2) / 2 - top))
        radius = round(max(x2 - x1, y2 - y1) / 2) + 6
        cv2.circle(picture, centre, radius, colour, 4, cv2.LINE_AA)
        place = (centre[0] + radius + 4, centre[1])
        cv2.putText(picture, f"#{i}", place, FONT, 1.1, colour, 3, cv2.LINE_AA)
    scale = 1200 / picture.shape[0]
    picture = cv2.resize(picture, None, fx=scale, fy=scale, interpolation=cv2.INTER_AREA)
    panel = np.full((1200, PANEL, 3), 250, np.uint8)
    for row, line in enumerate(report(checked, analysis, settings["pimples"])):
        title = bool(line) and not line.startswith(" ")
        place = (24, 48 + row * 36)
        cv2.putText(panel, line, place, FONT, 0.8, INK, 2 if title else 1, cv2.LINE_AA)
    keys = ((RED, "spot the app shows"), (GREY, "ignored mark"), (BLUE, "wrinkle mark"))
    for row, (colour, text) in enumerate(keys):
        y = 1090 + row * 36
        cv2.circle(panel, (36, y - 8), 10, colour, 4, cv2.LINE_AA)
        cv2.putText(panel, text, (60, y), FONT, 0.75, INK, 1, cv2.LINE_AA)
    return np.hstack([picture, panel])


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Draw the result of a scan.")
    parser.add_argument("photos", nargs="+", type=Path, help="photos or folders")
    parser.add_argument("--out", type=Path, default=OUT)
    args = parser.parse_args(argv)
    args.out.mkdir(parents=True, exist_ok=True)
    if not get_settings().scan_models_dir:
        print("SCAN_MODELS_DIR is not set in .env")
        return 1
    analyzer = get_analyzer()
    files = [f for p in args.photos for f in (sorted(p.iterdir()) if p.is_dir() else [p])]
    for file in files:
        try:
            checked = analyzer.check_photo(file.read_bytes())
        except PhotoRefused as refusal:
            print(f"{file.name}: refused - {' '.join(p['message'] for p in refusal.problems)}")
            continue
        analysis = analyzer.analyze(checked.photo, checked.face)
        target = args.out / f"{file.name.split('.')[0]}_result.jpg"
        ok, data = cv2.imencode(".jpg", draw(checked, analysis, analyzer.settings))
        if not ok:
            print(f"{file.name}: the picture could not be written")
            continue
        target.write_bytes(data.tobytes())
        print(f"{file.name} -> {target}")
        print("\n".join(report(checked, analysis, analyzer.settings["pimples"])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
