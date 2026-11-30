"""The photo models' steps around the networks, with fake networks (the real ones are compared with
ml/ by `python -m app.scripts.check_models`; the model files are never in the repository)."""

import hashlib
import json
import time
from concurrent.futures import ThreadPoolExecutor

import numpy as np
import pytest

from app.scripts.check_models import compare
from app.services.skin_ai import analyzer as analyzer_module
from app.services.skin_ai import lesion_types, pimples, wrinkles
from app.services.skin_ai.analyzer import Analyzer
from app.services.skin_ai.faces import Face, crop_box
from app.services.skin_ai.model_files import NAMES, ModelsUnavailable, load_manifest

PIMPLES = {
    "margin": 0.2, "tile": 1024, "overlap": 256, "tile_nms_iou": 0.7, "merge_iou": 0.5,
    "max_detections": 434, "display_cutoff": 0.2, "count_cutoff": 0.13, "mild_up_to": 14,
    "moderate_up_to": 69,
}  # fmt: skip
TYPES = {
    "classes": ["whitehead", "papule", "pustule"], "size": 96, "close_up_scale": 3.0,
    "close_up_min": 64,
}  # fmt: skip
WRINKLES = {
    "margins": {"left": 0.2, "right": 0.2, "top": 0.5, "bottom": 0.2}, "crop_longest_side": 640,
    "input_size": 512, "cutoff": 0.6, "min_pixels": 30, "mild_from_percent": 1.0,
    "moderate_from_percent": 2.5,
}  # fmt: skip
FACE = {"detection_max_side": 640, "min_score": 0.8}


class FakeSession:
    """Answers every call with the same output and remembers what it was given."""

    def __init__(self, answer):
        self.answer = answer
        self.seen = []

    def get_inputs(self):
        return [type("Input", (), {"name": "x"})]

    def run(self, _, inputs):
        self.seen.append(inputs["x"])
        return [self.answer(inputs["x"])]


def yolo(*candidates):
    """A YOLO answer (1 x 5 x N) from (centre x, centre y, width, height, confidence) rows."""
    array = np.array(candidates, np.float32).reshape(-1, 5).T[None]
    return FakeSession(lambda x: array)


# ---------- tiles, letterbox, duplicates ----------


@pytest.mark.parametrize(
    ("length", "expected"),
    [(500, [0]), (1024, [0]), (1025, [0, 1]), (1792, [0, 768]), (2000, [0, 768, 976])],
)
def test_tiles_cover_the_whole_length(length, expected):
    origins = pimples.tile_origins(length, 1024, 256)
    assert origins == expected
    assert origins[-1] + 1024 >= length


def test_letterbox_keeps_the_proportions_and_centres():
    canvas, scale, left, top = pimples.letterbox(np.zeros((512, 256, 3), np.uint8), 1024)
    assert (canvas.shape, scale, left, top) == ((1024, 1024, 3), 2.0, 256, 0)
    assert canvas[0, 0].tolist() == [114] * 3 and canvas[500, 512].tolist() == [0] * 3


def test_a_full_tile_is_not_changed():
    picture = np.random.default_rng(0).integers(0, 255, (1024, 1024, 3)).astype(np.uint8)
    canvas, scale, left, top = pimples.letterbox(picture, 1024)
    assert (canvas == picture).all() and (scale, left, top) == (1.0, 0, 0)


def test_nms_keeps_the_most_confident_of_overlapping_boxes():
    boxes = np.array([[0, 0, 10, 10], [1, 0, 11, 10], [50, 50, 60, 60]], np.float32)
    assert pimples.nms(boxes, np.array([0.5, 0.9, 0.3]), 0.5).tolist() == [1, 2]
    assert len(pimples.nms(np.zeros((0, 4)), np.zeros(0), 0.5)) == 0


def test_low_confidence_candidates_are_dropped():
    session = yolo((100, 100, 20, 20, 0.5), (300, 300, 20, 20, 0.13), (400, 400, 20, 20, 0.14))
    boxes, scores = pimples.find(session, np.zeros((1024, 1024, 3), np.uint8), PIMPLES)
    assert scores.tolist() == pytest.approx([0.5, 0.14])
    assert boxes[0].tolist() == [90, 90, 110, 110]


def test_the_same_spot_in_two_tiles_counts_once():
    """Two tiles of a 1,792 px wide crop: the second starts at 768."""
    answers = iter([
        np.array([[[900], [500], [20], [20], [0.6]]], np.float32),
        np.array([[[900 - 768], [500], [20], [20], [0.8]]], np.float32),
    ])  # fmt: skip
    session = FakeSession(lambda x: next(answers))
    boxes, scores = pimples.find(session, np.zeros((1024, 1792, 3), np.uint8), PIMPLES)
    assert len(session.seen) == 2
    assert scores.tolist() == pytest.approx([0.8]) and boxes[0].tolist() == [890, 490, 910, 510]


def test_a_small_crop_is_enlarged_and_its_boxes_scaled_back():
    boxes, _ = pimples.find(
        yolo((512, 512, 40, 40, 0.9)), np.zeros((512, 512, 3), np.uint8), PIMPLES
    )
    assert boxes[0].tolist() == [246, 246, 266, 266]


def test_the_network_gets_rgb_between_0_and_1():
    session = yolo((100, 100, 20, 20, 0.5))
    blue = np.zeros((1024, 1024, 3), np.uint8)
    blue[..., 0] = 255  # OpenCV: blue first
    pimples.find(session, blue, PIMPLES)
    (tensor,) = session.seen
    assert tensor.shape == (1, 3, 1024, 1024) and tensor.dtype == np.float32
    assert tensor[0, :, 0, 0].tolist() == [0, 0, 1]


@pytest.mark.parametrize(
    ("count", "level"), [(0, "mild"), (14, "mild"), (15, "moderate"), (69, "moderate"),
                         (70, "severe")]
)  # fmt: skip
def test_acne_level_limits(count, level):
    assert pimples.grade(count, PIMPLES) == level


# ---------- lesion types ----------


@pytest.mark.parametrize(
    ("box", "expected"),
    [((100, 100, 140, 140), (60, 60, 180, 180)),  # 3 x 40 px
     ((100, 100, 110, 110), (73, 73, 137, 137)),  # at least 64 px
     ((0, 0, 40, 40), (0, 0, 120, 120))],  # shifted inside, not cut
)  # fmt: skip
def test_close_up_square(box, expected):
    assert lesion_types.close_up_square(box, 500, 400, 3.0, 64) == expected


def test_classify_many_spots_in_batches():
    session = FakeSession(lambda x: np.tile([0.1, 0.2, 0.7], (len(x), 1)).astype(np.float32))
    boxes = np.array([[10, 10, 30, 30]] * 70, np.float32)
    result = lesion_types.classify(session, np.zeros((200, 200, 3), np.uint8), boxes, TYPES)
    assert result.shape == (70, 3) and [len(x) for x in session.seen] == [32, 32, 6]
    assert session.seen[0].shape[1:] == (3, 96, 96)


def test_no_spot_needs_no_network():
    session = FakeSession(lambda x: x)
    result = lesion_types.classify(
        session, np.zeros((9, 9, 3), np.uint8), np.zeros((0, 4)), TYPES
    )
    assert result.shape == (0, 3) and session.seen == []


# ---------- wrinkles ----------


@pytest.mark.parametrize("zoom", [1, 2, 4])
def test_the_face_share_does_not_depend_on_the_photo_size(zoom):
    face = Face(x=100 * zoom, y=150 * zoom, width=200 * zoom, height=250 * zoom, score=0.9)
    photo = np.full((500 * zoom, 400 * zoom, 3), 128, np.uint8)
    square, placement = wrinkles.model_input(photo, face, WRINKLES)
    assert square.shape == (512, 512, 3)
    assert placement.face_area == pytest.approx(200 * 250 * (512 / 425) ** 2, rel=0.01)


def test_wrinkle_percent_and_specks():
    probability = np.zeros((1, 1, 512, 512), np.float32)
    probability[0, 0, 200, 100:200] = 0.9  # a 100 px line
    probability[0, 0, 300, 100:110] = 0.9  # a 10 px speck: dropped
    probability[0, 0, 400, 100:200] = 0.59  # not sure enough
    face = Face(x=50, y=50, width=100, height=100, score=0.9)
    photo = np.zeros((300, 300, 3), np.uint8)
    marks, percent, sure, placement = wrinkles.find(
        FakeSession(lambda x: probability), photo, face, WRINKLES
    )
    assert marks.sum() == 100 and sure == pytest.approx(0.9)
    assert percent == pytest.approx(100 / placement.face_area * 100)


@pytest.mark.parametrize(
    ("percent", "level"),
    [(0, None), (0.99, None), (1.0, "mild"), (2.49, "mild"), (2.5, "moderate"), (20, "moderate")],
)
def test_wrinkle_levels_have_no_severe(percent, level):
    assert wrinkles.level(percent, WRINKLES) == level


def test_crop_box_stays_inside_the_photo():
    face = Face(x=5, y=5, width=100, height=100, score=0.9)
    assert crop_box(face, 110, 300, 0.2, 0.5, 0.2, 0.2) == (0, 0, 110, 125)


# ---------- model files ----------


def make_folder(folder):
    models = {}
    for name, settings in zip(NAMES, (FACE, PIMPLES, TYPES, WRINKLES), strict=True):
        content = f"model {name}".encode()
        (folder / f"{name}.onnx").write_bytes(content)
        models[name] = {
            "file": f"{name}.onnx", "sha256": hashlib.sha256(content).hexdigest(), **settings,
        }  # fmt: skip
    (folder / "models.json").write_text(json.dumps({"version": "test", "models": models}))


def test_manifest_is_read_and_checked(tmp_path):
    make_folder(tmp_path)
    files = load_manifest(tmp_path)
    assert files.version == "test" and files.settings["pimples"]["tile"] == 1024
    assert files.paths["face"].exists()


@pytest.mark.parametrize("problem", ["changed", "missing_file", "missing_manifest", "broken"])
def test_wrong_model_files_are_refused(tmp_path, problem):
    make_folder(tmp_path)
    if problem == "changed":
        (tmp_path / "wrinkles.onnx").write_bytes(b"another model")
    elif problem == "missing_file":
        (tmp_path / "types.onnx").unlink()
    elif problem == "missing_manifest":
        (tmp_path / "models.json").unlink()
    else:
        (tmp_path / "models.json").write_text("{")
    with pytest.raises(ModelsUnavailable):
        load_manifest(tmp_path)


def test_no_folder_means_unavailable():
    with pytest.raises(ModelsUnavailable):
        load_manifest("")


# ---------- one photo through everything ----------


@pytest.fixture
def analyzer(tmp_path, monkeypatch) -> Analyzer:
    make_folder(tmp_path)
    line = np.zeros((1, 1, 512, 512), np.float32)
    line[0, 0, 200:203, 0:512] = 0.9
    sessions = {
        "pimples": yolo((100, 100, 40, 40, 0.5), (600, 600, 40, 40, 0.15)),
        "types": FakeSession(lambda x: np.tile([0.1, 0.7, 0.2], (len(x), 1)).astype(np.float32)),
        "wrinkles": FakeSession(lambda x: line),
    }
    monkeypatch.setattr(
        analyzer_module, "open_session", lambda path, threads: sessions[path.stem]
    )
    return Analyzer(str(tmp_path), threads=1)


def test_analysis_of_one_photo(analyzer: Analyzer):
    face = Face(x=200, y=200, width=400, height=400, score=0.95)
    analysis = analyzer.analyze(np.zeros((1200, 1200, 3), np.uint8), face)

    assert analysis.model_version == "test"
    first, second = analysis.spots
    # the crop starts at (120, 120) and is 560 px, enlarged to 1,024 for the network
    assert first.box[0] == pytest.approx(120 + 80 * 560 / 1024, abs=0.01)
    assert first.shown is True and second.shown is False  # 0.15: counted, not drawn
    assert first.type == "papule" and first.type_confidence == pytest.approx(0.7)
    assert analysis.wrinkle_confidence == pytest.approx(0.9)
    assert analysis.wrinkle_percent > 0 and analysis.wrinkle_marks.shape == (512, 512)
    assert set(analysis.seconds) == {"pimples", "types", "wrinkles"}


def test_the_check_sees_every_kind_of_difference(analyzer: Analyzer):
    face = Face(x=200, y=200, width=400, height=400, score=0.95)
    analysis = analyzer.analyze(np.zeros((1200, 1200, 3), np.uint8), face)
    same = {
        "boxes": [s.box for s in analysis.spots],
        "scores": [s.confidence for s in analysis.spots],
        "types": [[0.1, 0.7, 0.2]] * 2,
        "wrinkle_percent": analysis.wrinkle_percent,
        "wrinkle_level": analysis.wrinkle_level or "none",
    }
    classes = TYPES["classes"]
    assert compare(same, analysis, classes) == []
    for change in (
        {"boxes": [same["boxes"][0], (0, 0, 5, 5)]},
        {"scores": [0.9, 0.9]},
        {"types": [[0.9, 0.1, 0.0]] * 2},
        {"wrinkle_percent": analysis.wrinkle_percent + 0.1},
        {"wrinkle_level": "other"},
        {"boxes": [], "scores": [], "types": []},
    ):
        assert compare(same | change, analysis, classes), change


# ---------- the analyzer of the server ----------


@pytest.fixture
def no_analyzer_yet():
    analyzer_module._load.cache_clear()
    yield
    analyzer_module._load.cache_clear()


def test_two_first_scans_at_once_load_the_models_once(monkeypatch, no_analyzer_yet):
    """Found in the real run (Step 6.2): twice the memory, and two photos analysed at once."""
    loaded = []

    def slow_load(folder, threads):
        loaded.append(folder)
        time.sleep(0.2)
        return object()

    monkeypatch.setattr(analyzer_module, "Analyzer", slow_load)
    with ThreadPoolExecutor(4) as pool:
        futures = [pool.submit(analyzer_module.get_analyzer) for _ in range(4)]
        analyzers = {id(f.result()) for f in futures}
    assert len(loaded) == 1 and len(analyzers) == 1


def test_models_that_come_back_are_loaded_at_the_next_scan(monkeypatch, no_analyzer_yet):
    def missing(folder, threads):
        raise ModelsUnavailable("no files")

    monkeypatch.setattr(analyzer_module, "Analyzer", missing)
    with pytest.raises(ModelsUnavailable):
        analyzer_module.get_analyzer()
    monkeypatch.setattr(analyzer_module, "Analyzer", lambda folder, threads: "ready")
    assert analyzer_module.get_analyzer() == "ready"
