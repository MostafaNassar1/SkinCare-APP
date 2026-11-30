r"""Measure the photo checks and the face size used for scans (Phase 3 Step 5.3).

    cd backend; .venv\Scripts\activate
    python -m app.scripts.measure_photo_checks [--data C:\SkinCareData] [--only a b c d e f g h]

VALIDATION photos only (never the test). It uses the checks themselves, so the report always
describes the code that runs:
  a  natural portraits (FFHQ): how many each check would refuse
  b  the same portraits blurred: how many are refused
  c  acne faces at DETAILED_FACE px, blurred: pimples found, photos refused
  d  acne faces at several sizes: level compared with the experts' grade
  e  lesion types on the original photo and on the shrunk one
  f  selfies/<folder>/: what the checks answer (the student's own photos, never shared)
  g  time of a whole scan of acne photos, checks and shrinking included
  h  tilted photos: levels compared with the same photo upright, and the tilt of natural photos
"""

import argparse
import json
import sys
import time
from collections import Counter
from dataclasses import replace
from pathlib import Path

import cv2
import numpy as np

from app.core.config import get_settings
from app.services.skin_ai import lesion_types, photo_checks, pimples, wrinkles
from app.services.skin_ai.analyzer import Analyzer
from app.services.skin_ai.faces import Face, crop_box
from app.services.skin_ai.photo_checks import PhotoRefused

LEVELS = ("mild", "moderate", "severe")


def resized(photo: np.ndarray, face: Face, width: int) -> tuple[np.ndarray, Face, float]:
    """The photo with a face `width` px wide (never enlarged), and the scale."""
    k = min(1.0, width / face.width)
    if k < 1:
        photo = cv2.resize(photo, None, fx=k, fy=k, interpolation=cv2.INTER_AREA)
    landmarks = tuple((x * k, y * k) for x, y in face.landmarks)
    face = Face(face.x * k, face.y * k, face.width * k, face.height * k, face.score, landmarks)
    return photo, face, k


def gauss(photo: np.ndarray, face: Face, share: float) -> np.ndarray:
    return cv2.GaussianBlur(photo, (0, 0), face.width * share)


def motion(photo: np.ndarray, face: Face, share: float) -> np.ndarray:
    size = max(3, int(face.width * share) | 1)
    kernel = np.zeros((size, size), np.float32)
    kernel[size // 2] = 1
    turn = cv2.getRotationMatrix2D((size // 2, size // 2), 30, 1)
    kernel = cv2.warpAffine(kernel, turn, (size, size))
    return cv2.filter2D(photo, -1, kernel / kernel.sum())


BLURS = [("none", None, 0.0)]
BLURS += [("gauss", gauss, s) for s in (0.001, 0.002, 0.003, 0.004, 0.006)]
BLURS += [("motion", motion, s) for s in (0.01, 0.02, 0.04)]


def tilt(photo: np.ndarray, degrees: float) -> np.ndarray:
    """The whole photo turned (the canvas grows, nothing is cut off)."""
    height, width = photo.shape[:2]
    turn = cv2.getRotationMatrix2D((width / 2, height / 2), degrees, 1)
    cos, sin = abs(turn[0, 0]), abs(turn[0, 1])
    new_w, new_h = int(width * cos + height * sin), int(width * sin + height * cos)
    turn[:, 2] += [(new_w - width) / 2, (new_h - height) / 2]
    return cv2.warpAffine(photo, turn, (new_w, new_h), borderMode=cv2.BORDER_REPLICATE)


def blurry(photo: np.ndarray, face: Face) -> bool:
    m = photo_checks.measure(photo, face)
    wide = replace(m, face_width=float(photo_checks.MIN_FACE))
    return "photo_blurry" in photo_checks.problems_of(wide)


class Bench:
    def __init__(self, data: Path) -> None:
        settings = get_settings()
        self.data = data
        self.ai = Analyzer(settings.scan_models_dir, settings.scan_threads)
        self.config = self.ai.settings["pimples"]
        manifests = data / "prepared" / "manifests"

        def validation(name: str) -> list[dict]:
            rows = json.loads((manifests / name).read_text(encoding="utf-8"))["images"]
            return [row for row in rows if row["split"] == "val"]

        self.acne = sorted(validation("pimples.json"), key=lambda p: p["file"])
        faces = [p for p in validation("segmentation.json") if p["source"] == "ffhq_wrinkle"]
        # the manifest's paths are relative to one of the data folders
        reference = data / "prepared" / "server_check" / "reference.json"
        files = [p["file"] for p in json.loads(reference.read_text(encoding="utf-8"))["photos"]]
        base = Path(next(f for f in files if f.endswith(".png")))
        while not (base / faces[0]["file"]).exists():
            base = base.parent
        self.portraits = [base / p["file"] for p in faces]

    def load(self, path: Path) -> tuple[np.ndarray, list[Face]]:
        photo = cv2.imread(str(path))
        return photo, self.ai.find_faces(photo)

    def find(self, photo: np.ndarray, face: Face) -> tuple[np.ndarray, np.ndarray]:
        m = self.config["margin"]
        height, width = photo.shape[:2]
        left, top, right, bottom = crop_box(face, width, height, m, m, m, m)
        boxes, scores = pimples.find(
            self.ai._sessions["pimples"], photo[top:bottom, left:right], self.config
        )
        return boxes + np.array([left, top, left, top], np.float32), scores

    def natural(self) -> dict:
        refused: Counter = Counter()
        for path in self.portraits:
            photo, found = self.load(path)
            if len(found) != 1:
                refused["several_faces" if found else "no_face"] += 1
                continue
            m = photo_checks.measure(photo, found[0])
            # these portraits are 1,024 px pictures: their size is not the question here
            wide = replace(m, face_width=float(photo_checks.MIN_FACE))
            refused.update(photo_checks.problems_of(wide))
        return {"photos": len(self.portraits), "refused": dict(refused)}

    def blurred_portraits(self) -> dict:
        rows = []
        for path in self.portraits[::3]:
            photo, found = self.load(path)
            if found:
                rows.append((photo, found[0]))
        out = {}
        for name, how, share in BLURS:
            refused = sum(blurry(how(p, f, share) if how else p, f) for p, f in rows)
            out[f"{name} {share}"] = f"{refused}/{len(rows)} refused"
        return out

    def blurred_acne(self) -> dict:
        rows = []
        for item in self.acne[::6]:
            photo, found = self.load(self.data / "sources" / item["file"])
            if found and found[0].width >= photo_checks.DETAILED_FACE:
                rows.append((item, *resized(photo, found[0], photo_checks.DETAILED_FACE)))
        out = {"faces": len(rows)}
        for name, how, share in BLURS:
            right = dots = real = refused = 0
            for item, photo, face, k in rows:
                copy = how(photo, face, share) if how else photo
                refused += blurry(copy, face)
                boxes, scores = self.find(copy, face)
                boxes = boxes[scores >= self.config["display_cutoff"]]
                truth = np.array([b["box"] for b in item["boxes"]], float).reshape(-1, 4) * k
                used: set[int] = set()
                for box in boxes:
                    x, y = (box[:2] + box[2:]) / 2
                    for j, (x1, y1, x2, y2) in enumerate(truth):
                        if j not in used and x1 <= x <= x2 and y1 <= y <= y2:
                            used.add(j)
                            break
                right, dots, real = right + len(used), dots + len(boxes), real + len(truth)
            out[f"{name} {share}"] = {
                "refused": refused,
                "dots_right": round(right / max(dots, 1), 2),
                "pimples_found": round(right / real, 2),
            }
        return out

    def sizes(self) -> dict:
        widths = {"700": 700, "1000": 1000, "1400": 1400, "full": 10**6}
        answers: dict[str, list] = {name: [] for name in widths}
        for item in self.acne:
            photo, found = self.load(self.data / "sources" / item["file"])
            if not found:
                continue
            grade = item["expert_grade"].replace("very_", "")
            for name, width in widths.items():
                small, face, _ = resized(photo, found[0], width)
                level = pimples.grade(len(self.find(small, face)[1]), self.config)
                answers[name].append((grade, level))
        return {
            name: {
                "photos": len(rows),
                "same_level": round(float(np.mean([a == b for a, b in rows])), 3),
                "expert_rows_model_columns": [
                    [rows.count((a, b)) for b in LEVELS] for a in LEVELS
                ],
            }
            for name, rows in answers.items()
        }

    def types(self) -> dict:
        sys.path.insert(0, str(Path(__file__).resolve().parents[3] / "ml"))
        from skincare_ml.lesion_types import labelled_examples, load_answers

        folder = self.data / "prepared" / "lesion_types"
        queues = [
            json.loads(f.read_text(encoding="utf-8"))["items"]
            for f in sorted(folder.glob("round*_queue.json"))
        ]
        answers: dict[str, str] = {}
        for file in sorted(folder.glob("round*_answers.jsonl")):
            answers |= load_answers(file)
        settings = self.ai.settings["types"]
        by_file: dict[str, list[dict]] = {}
        for example in labelled_examples(queues, answers):
            if example["split"] == "val":
                by_file.setdefault(example["file"], []).append(example)
        truth: list[str] = []
        guesses: dict[str, list[str]] = {"original": [], "1000": [], "700": []}
        for file, items in by_file.items():
            photo, found = self.load(self.data / "sources" / file)
            if not found:
                continue
            boxes = np.array([i["box"] for i in items], np.float32)
            truth += [i["label"] for i in items]
            for name, width in (("original", 10**6), ("1000", 1000), ("700", 700)):
                copy, _, k = resized(photo, found[0], width)
                rows = lesion_types.classify(
                    self.ai._sessions["types"], copy, boxes * k, settings
                )
                guesses[name] += [settings["classes"][i] for i in rows.argmax(1)]

        out: dict = {"spots": len(truth)}
        for name, guess in guesses.items():
            pairs = list(zip(truth, guess, strict=True))
            recall = {
                c: round(float(np.mean([g == c for t, g in pairs if t == c])), 3)
                for c in settings["classes"]
            }
            same = np.mean([a == b for a, b in zip(guess, guesses["original"], strict=True)])
            out[name] = {
                "recall": recall,
                "balanced_accuracy": round(float(np.mean(list(recall.values()))), 3),
                "same_as_original": round(float(same), 3),
            }
        return out

    def selfies(self) -> dict:
        out = {}
        for path in sorted((self.data / "selfies").rglob("*")):
            if not path.is_file():
                continue
            numbers: dict = {}
            try:
                photo = photo_checks.decode(path.read_bytes())
                found = self.ai.find_faces(photo)
                if len(found) == 1:
                    m = photo_checks.measure(photo, found[0])
                    numbers = {k: round(v, 3) for k, v in vars(m).items()}
                photo_checks.check(photo, found)
                codes = ["accepted"]
            except PhotoRefused as refusal:
                codes = refusal.codes
            out[f"{path.parent.name}/{path.name[-16:]}"] = {"answer": codes, **numbers}
        return out

    def timing(self) -> dict:
        seconds, refused = [], Counter()
        for item in self.acne[::8]:
            data = (self.data / "sources" / item["file"]).read_bytes()
            began = time.perf_counter()
            try:
                checked = self.ai.check_photo(data)
            except PhotoRefused as refusal:
                refused.update(refusal.codes)
                continue
            self.ai.analyze(checked.photo, checked.face)
            seconds.append(time.perf_counter() - began)
        return {
            "accepted": len(seconds),
            "refused": dict(refused),
            "median_seconds": round(float(np.median(seconds)), 1),
            "largest_seconds": round(max(seconds), 1),
        }

    def tilted(self) -> dict:
        def one_face(photo: np.ndarray) -> tuple[np.ndarray, Face] | None:
            found = self.ai.find_faces(photo)
            return photo_checks.shrink(photo, found[0]) if len(found) == 1 else None

        def acne_level(photo: np.ndarray, face: Face) -> str:
            return pimples.grade(len(self.find(photo, face)[1]), self.config)

        def wrinkle_level(photo: np.ndarray, face: Face) -> str | None:
            settings = self.ai.settings["wrinkles"]
            percent = wrinkles.find(self.ai._sessions["wrinkles"], photo, face, settings)[1]
            return wrinkles.level(percent, settings)

        kinds = {
            "wrinkles": (self.portraits[::2], wrinkle_level),
            "acne": ([self.data / "sources" / i["file"] for i in self.acne[::8]], acne_level),
        }
        out: dict = {}
        natural = []
        for item in self.acne:
            _, found = self.load(self.data / "sources" / item["file"])
            if len(found) == 1:
                natural.append(photo_checks.measure_tilt(found[0]))
        out["tilt_of_acne_photos_p50_p95_p99_max"] = [
            round(float(np.percentile(natural, p)), 1) for p in (50, 95, 99, 100)
        ]
        for name, (paths, level) in kinds.items():
            rows = []
            for path in paths:
                photo = cv2.imread(str(path))
                straight = one_face(photo)
                if straight:
                    rows.append((photo, level(*straight)))
            out[f"{name}_photos"] = len(rows)
            for degrees in (1, 10, 15, 20, 30, 45, 60, 180):
                same = lost = measured = 0
                for photo, upright in rows:
                    turned = one_face(tilt(photo, degrees))
                    if turned is None:
                        lost += 1
                    else:
                        measured += 1
                        same += level(*turned) == upright
                out[f"{name} {degrees} degrees"] = {
                    "face_not_found": lost,
                    "same_level": round(same / max(measured, 1), 2),
                }
        return out


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Measure the photo checks.")
    parser.add_argument("--data", type=Path, default=Path(r"C:\SkinCareData"))
    parser.add_argument("--only", nargs="+", default=list("abcdefgh"))
    args = parser.parse_args(argv)
    bench = Bench(args.data)
    parts = {
        "a": bench.natural,
        "b": bench.blurred_portraits,
        "c": bench.blurred_acne,
        "d": bench.sizes,
        "e": bench.types,
        "f": bench.selfies,
        "g": bench.timing,
        "h": bench.tilted,
    }
    target = args.data / "prepared" / "server_check" / "photo_checks.json"
    results = json.loads(target.read_text(encoding="utf-8")) if target.exists() else {}
    for part in args.only:
        results[part] = parts[part]()
        print(part, parts[part].__name__, json.dumps(results[part], indent=1), flush=True)
        target.write_text(json.dumps(results, indent=1) + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
