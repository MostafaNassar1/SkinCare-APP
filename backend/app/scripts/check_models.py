r"""Prove that the backend gives the same scan results as the ml/ code, and measure time and memory.

    cd backend; .venv\Scripts\activate
    python -m app.scripts.check_models [--reference C:\...\reference.json] [--folder C:\...]

Reference: ml/scripts/write_server_reference.py (validation photos, PyTorch + Ultralytics).
Same = same faces, every spot matched (box overlap >= 0.9, confidence within 0.02), same lesion
types, wrinkle amount within 0.02 points of the face box and the same levels. Nothing is saved.
"""

import argparse
import json
import os
import sys
import time
from pathlib import Path

import cv2
import numpy as np

from app.core.config import get_settings
from app.services.skin_ai import pimples
from app.services.skin_ai.analyzer import Analyzer

REFERENCE = Path(r"C:\SkinCareData\prepared\server_check\reference.json")
SAME_BOX, SAME_SCORE, SAME_PERCENT = 0.9, 0.02, 0.02


def peak_memory_mb() -> int | None:
    """Largest memory this process used (Windows and Linux)."""
    if sys.platform == "win32":
        import ctypes
        from ctypes import wintypes

        class Counters(ctypes.Structure):
            _fields_ = [("cb", wintypes.DWORD), ("faults", wintypes.DWORD)] + [
                (name, ctypes.c_size_t)
                for name in ("peak", "now", "a", "b", "c", "d", "e", "f")
            ]

        counters = Counters()
        counters.cb = ctypes.sizeof(counters)
        process = ctypes.windll.kernel32.GetCurrentProcess
        process.restype = wintypes.HANDLE
        get = ctypes.windll.psapi.GetProcessMemoryInfo
        get.argtypes = [wintypes.HANDLE, ctypes.POINTER(Counters), wintypes.DWORD]
        if not get(process(), ctypes.byref(counters), counters.cb):
            return None
        return counters.peak // 2**20
    import resource

    return resource.getrusage(resource.RUSAGE_SELF).ru_maxrss // 1024


def iou(a, b) -> float:
    width = min(a[2], b[2]) - max(a[0], b[0])
    height = min(a[3], b[3]) - max(a[1], b[1])
    overlap = max(0.0, width) * max(0.0, height)
    area = (a[2] - a[0]) * (a[3] - a[1]) + (b[2] - b[0]) * (b[3] - b[1]) - overlap
    return overlap / area if area else 0.0


def compare(expected: dict, analysis, classes: list[str]) -> list[str]:
    """The differences between a reference row and our analysis (empty = same)."""
    problems = []
    if len(expected["boxes"]) != len(analysis.spots):
        problems.append(f"{len(expected['boxes'])} spots expected, {len(analysis.spots)} found")
    left = list(analysis.spots)
    for box, score, types in zip(
        expected["boxes"], expected["scores"], expected["types"], strict=True
    ):
        best = max(left, key=lambda s: iou(s.box, box), default=None)
        if best is None or iou(best.box, box) < SAME_BOX:
            problems.append(f"spot {[round(v) for v in box]} not found")
            continue
        left.remove(best)
        if abs(best.confidence - score) > SAME_SCORE:
            problems.append(f"confidence {score:.3f} expected, {best.confidence:.3f}")
        if best.type != classes[int(np.argmax(types))]:
            problems.append(f"type {classes[int(np.argmax(types))]} expected, {best.type}")
    if abs(expected["wrinkle_percent"] - analysis.wrinkle_percent) > SAME_PERCENT:
        problems.append(
            f"wrinkles {expected['wrinkle_percent']:.3f}% expected, "
            f"{analysis.wrinkle_percent:.3f}%"
        )
    if expected["wrinkle_level"] != (analysis.wrinkle_level or "none"):
        problems.append(f"wrinkle level {expected['wrinkle_level']} expected")
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Check the backend's models.")
    parser.add_argument("--reference", type=Path, default=REFERENCE)
    parser.add_argument("--folder", default=None, help="instead of SCAN_MODELS_DIR")
    parser.add_argument("--threads", type=int, default=None)
    args = parser.parse_args(argv)
    settings = get_settings()
    start_memory = peak_memory_mb()
    began = time.perf_counter()
    analyzer = Analyzer(
        args.folder or settings.scan_models_dir, args.threads or settings.scan_threads
    )
    print(f"models {analyzer.version} loaded in {time.perf_counter() - began:.1f} s")
    config = analyzer.settings["pimples"]

    rows = json.loads(args.reference.read_text(encoding="utf-8"))["photos"]
    different, timings = 0, []
    for expected in rows:
        path = Path(expected["file"])
        photo = cv2.imread(str(path))
        began = time.perf_counter()
        found = analyzer.find_faces(photo)
        face_seconds = time.perf_counter() - began
        if len(found) != expected["faces"]:
            different += 1
            print(f"{path.name}: {expected['faces']} faces expected, {len(found)} found")
            continue
        if not found:
            continue
        analysis = analyzer.analyze(photo, found[0])
        problems = compare(expected, analysis, analyzer.settings["types"]["classes"])
        different += bool(problems)
        for problem in problems:
            print(f"{path.name}: {problem}")
        margin = config["margin"]
        sides = [
            min(int(side * (1 + 2 * margin)), full)
            for side, full in zip(
                (found[0].width, found[0].height), reversed(photo.shape[:2]), strict=True
            )
        ]
        tiles = int(
            np.prod([len(pimples.tile_origins(s, config["tile"], config["overlap"])) for s in sides])
        )
        timings.append((tiles, face_seconds + sum(analysis.seconds.values()), analysis.seconds))
    print(f"{len(rows)} photos, {different} different")
    for tiles in sorted({t[0] for t in timings}):
        group = [t for t in timings if t[0] == tiles]
        parts = {
            name: round(float(np.median([t[2][name] for t in group])), 2) for name in group[0][2]
        }
        print(
            f"  {tiles:2} tiles: {len(group):2} photos, median {np.median([t[1] for t in group]):.1f} s"
            f" in total {parts}"
        )
    print(f"memory: {start_memory} MB before the models, peak {peak_memory_mb()} MB")
    print(f"threads: {args.threads or settings.scan_threads} of {os.cpu_count()}")
    return 1 if different else 0


if __name__ == "__main__":
    sys.exit(main())
