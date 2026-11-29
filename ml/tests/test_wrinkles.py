import hashlib
import importlib
import json
import sys
from pathlib import Path

import numpy as np
import pytest

from skincare_ml.faces import Face
from skincare_ml.wrinkles import (
    app_input,
    clean_marks,
    count_photo,
    level,
    percent_of_face,
    rank_correlation,
    summarise,
)

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


def _line(row: int, size: int = 60) -> np.ndarray:
    marks = np.zeros((size, size), bool)
    marks[row, 5:55] = True
    return marks


# ---------- marks, amount, level ----------


@pytest.mark.parametrize("zoom", [1, 2, 4])
def test_app_input_gives_a_512_square_and_the_same_face_share_at_any_photo_size(zoom):
    face = Face(x=100 * zoom, y=150 * zoom, width=200 * zoom, height=250 * zoom, score=0.9)
    photo = np.full((500 * zoom, 400 * zoom, 3), 128, np.uint8)
    picture, area = app_input(photo, face)
    assert picture.shape == (512, 512, 3)
    # crop: 280 x 425 of the face units, 425 -> 512 px
    assert area == pytest.approx(200 * 250 * (512 / 425) ** 2, rel=0.01)


def test_cutoff_and_specks():
    probability = np.zeros((20, 20), np.float32)
    probability[3, 2:12] = 0.60  # exactly at the cutoff: kept
    probability[10, 2:12] = 0.59
    probability[15, 15:18] = 0.95  # 3 px speck
    marks = clean_marks(probability, 0.60, 5)
    assert marks[3, 2:12].all() and marks.sum() == 10


def test_nothing_marked_gives_an_empty_result():
    assert clean_marks(np.zeros((10, 10), np.float32), 0.6, 5).sum() == 0


@pytest.mark.parametrize(
    "percent, expected",
    [(0, "none"), (0.99, "none"), (1.0, "mild"), (2.49, "mild"), (2.5, "moderate"), (9, "moderate")],
)
def test_levels_have_no_severe(percent, expected):
    assert level(percent, 1.0, 2.5) == expected


def test_percent_of_face():
    assert percent_of_face(_line(10), 1000) == pytest.approx(5.0)


# ---------- scores ----------


def test_a_small_shift_is_wrong_per_pixel_but_right_within_three():
    row = count_photo(_line(12), _line(10), 1000)
    assert row["overlap"] == 0
    assert row["marked_near_true"] == row["true_near_marked"] == 50
    far = count_photo(_line(20), _line(10), 1000)
    assert far["marked_near_true"] == far["true_near_marked"] == 0


def test_rank_correlation_with_ties_and_constants():
    assert rank_correlation([1, 2, 3], [10, 20, 90]) == pytest.approx(1)
    assert rank_correlation([1, 2, 3], [9, 5, 1]) == pytest.approx(-1)
    assert rank_correlation([1, 1, 1], [1, 2, 3]) is None
    assert rank_correlation([1, 1, 2], [4, 4, 9]) == pytest.approx(1)


def test_summary_of_perfect_and_of_missed_marks():
    rows = [count_photo(_line(10), _line(10), area) for area in (10000, 2500, 1000)]
    report = summarise(rows, 1.0, 2.5)  # 0.5% none, 2% mild, 5% moderate
    assert report["dice"] == report["precision"] == report["recall_3px"] == 1.0
    assert report["level_table_expert_rows_ours_columns"] == [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
    assert report["same_level"] == 1.0 and report["two_levels_off"] == 0

    nothing = np.zeros((60, 60), bool)
    missed = summarise([count_photo(nothing, _line(10), 1000)], 1.0, 2.5)
    assert missed["dice"] == 0 and missed["precision"] is None and missed["two_levels_off"] == 1


# ---------- freezing and the one-time test ----------


def _load(name, monkeypatch, tmp_path):
    monkeypatch.setenv("SKINCARE_DATA_DIR", str(tmp_path))
    monkeypatch.syspath_prepend(str(SCRIPTS))
    for module in ("freeze_wrinkle_settings", "final_test_wrinkles", "export_wrinkle_onnx"):
        sys.modules.pop(module, None)
    return importlib.import_module(name)


def _freeze(tmp_path):
    (tmp_path / "models").mkdir()
    (tmp_path / "prepared" / "unet_data_v2").mkdir(parents=True)
    weights = tmp_path / "models" / "weights.pt"
    weights.write_bytes(b"weights")
    index = tmp_path / "prepared" / "unet_data_v2" / "index.json"
    index.write_text("{}")
    frozen = {
        "model": {"file": "weights.pt", "sha256": hashlib.sha256(b"weights").hexdigest()},
        "data_index_sha256": hashlib.sha256(index.read_bytes()).hexdigest(),
        "settings": {},
    }
    (tmp_path / "models" / "wrinkle_settings.json").write_text(json.dumps(frozen))
    return weights, index


def test_frozen_settings_are_never_overwritten(monkeypatch, tmp_path):
    _freeze(tmp_path)
    freeze = _load("freeze_wrinkle_settings", monkeypatch, tmp_path)
    with pytest.raises(SystemExit):
        freeze.main([])


def test_final_test_runs_once_with_the_frozen_model_and_data_only(monkeypatch, tmp_path, capsys):
    weights, index = _freeze(tmp_path)
    final = _load("final_test_wrinkles", monkeypatch, tmp_path)
    monkeypatch.setattr(final, "load_model", lambda path: None)
    monkeypatch.setattr(final, "load_photos", lambda split: [split])
    monkeypatch.setattr(final, "evaluate", lambda model, photos, settings: {"split": photos[0]})

    weights.write_bytes(b"other weights")
    with pytest.raises(SystemExit):
        final.main([])
    weights.write_bytes(b"weights")
    index.write_text('{"changed": 1}')
    with pytest.raises(SystemExit):
        final.main([])
    index.write_text("{}")

    assert final.main([]) == 0
    result = list((tmp_path / "prepared" / "unet_evaluations").glob("*.json"))
    assert json.loads(result[0].read_text())["test"] == {"split": "test"}
    with pytest.raises(SystemExit):
        final.main([])
    assert "already been run" in capsys.readouterr().err


def test_same_level_on_both_photo_qualities(monkeypatch, tmp_path):
    freeze = _load("freeze_wrinkle_settings", monkeypatch, tmp_path)
    first = [{"percent": 0.5}, {"percent": 2.0}]
    second = [{"percent": 0.9}, {"percent": 2.6}]
    assert freeze.same_level_in_both(first, second, (1.0, 2.5)) == 0.5


# ---------- ONNX ----------


def test_exported_model_has_only_the_wrinkle_output_and_matches_pytorch(monkeypatch, tmp_path):
    import torch

    from skincare_ml.unet import UNet

    exporter = _load("export_wrinkle_onnx", monkeypatch, tmp_path)
    unet = UNet(pretrained=False).eval()
    model = exporter.WrinklesOnly(unet).eval()
    target = tmp_path / "small.onnx"
    exporter.export(model, target, size=64)
    session = exporter.load_onnx(target, threads=1)

    assert [o.name for o in session.get_outputs()] == ["wrinkles"]
    assert session.get_outputs()[0].shape == [1, 1, 64, 64]
    photo = torch.rand(3, 64, 64)
    with torch.inference_mode():
        expected = torch.sigmoid(unet(photo.unsqueeze(0))[:, 0])[0].numpy()
    assert np.abs(exporter.run_onnx(session, photo) - expected).max() < 1e-4
