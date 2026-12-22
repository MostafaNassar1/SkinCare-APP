"""The one-trip GPU round of Phase 3 Step 7: runs E-H, the queue and the USB package."""

import json
import sys
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"


@pytest.fixture
def scripts(monkeypatch, tmp_path):
    monkeypatch.setenv("SKINCARE_DATA_DIR", str(tmp_path))
    monkeypatch.syspath_prepend(str(SCRIPTS))
    for name in ("train_yolo", "train_queue", "make_gpu_package"):
        sys.modules.pop(name, None)
    import make_gpu_package
    import train_queue
    import train_yolo

    return train_yolo, train_queue, make_gpu_package


# ---------- runs E-H ----------


def test_new_runs_use_the_app_scale_data_from_general_weights(scripts):
    train_yolo = scripts[0]
    for run, weights in (("E", "yolo11m.pt"), ("F", "yolo26s.pt"), ("G", "yolo26m.pt"), ("H", "yolo26s.pt")):
        dataset, start, phone, _ = train_yolo.RUNS[run]
        assert (dataset, start, phone) == ("yolo_pimples_app", weights, False)
        settings = train_yolo.run_settings(run)
        assert settings["imgsz"] == 1024 and settings["epochs"] == 50 and settings["lr0"] == 0.002
        assert settings["workers"] == train_yolo.APP_WORKERS and settings["hsv_h"] == 0.0
        assert train_yolo.APP_RUNS[run] == 3
    assert train_yolo.APP_RUNS["D"] == 1 and train_yolo.run_settings("D")["epochs"] == 120
    assert train_yolo.MODEL_CONFIGS == {"H": "yolo26s-p2.yaml"}
    assert train_yolo.run_settings("E", workers=0)["workers"] == 0
    assert train_yolo.run_settings("E", smoke=True)["device"] == "cpu"


def test_starting_weights_never_download_into_the_repository(scripts, tmp_path):
    train_yolo = scripts[0]
    (tmp_path / "models").mkdir()
    (tmp_path / "models" / "yolo26s.pt").write_bytes(b"x")
    assert train_yolo.starting_weights("yolo26s.pt") == tmp_path / "models" / "yolo26s.pt"
    with pytest.raises(FileNotFoundError):
        train_yolo.starting_weights("pimples_unknown.pt")


def test_the_h_network_has_the_small_object_output():
    pytest.importorskip("ultralytics")
    from ultralytics import YOLO

    model = YOLO("yolo26s-p2.yaml").model
    assert len(model.model[-1].stride) == 4 and float(model.model[-1].stride.min()) == 4


# ---------- the queue ----------


def test_queue_order_puts_d_first_and_ends_with_benchmark_and_collect(scripts):
    queue = scripts[1]
    assert queue.ORDER[0] == "D" and queue.ORDER[-2:] == ("benchmark", "collect")
    assert set(queue.YOLO_RUNS) == {"D", "E", "F", "G", "H"}


def test_a_yolo_run_starts_resumes_retries_with_batch_two_or_is_done(scripts, tmp_path, monkeypatch):
    queue = scripts[1]
    first = queue.yolo_command("F", 1)
    assert first[-3:] == ["--run", "F", "--epoch-confidence"]
    folder = tmp_path / "prepared" / "yolo_runs" / "pimples_F"
    folder.mkdir(parents=True)  # a start that crashed before its first checkpoint
    assert queue.yolo_command("F", 2)[-3:] == ["--exist-ok", "--batch", "2"]
    (folder / "weights").mkdir()
    (folder / "weights" / "last.pt").write_bytes(b"x")
    monkeypatch.setattr(queue, "finished_checkpoint", lambda file: False)
    assert queue.yolo_command("F", 1)[-1] == "--resume"
    monkeypatch.setattr(queue, "finished_checkpoint", lambda file: True)
    assert queue.yolo_command("F", 1) is None  # finished before the marker was written
    assert not queue.is_done("F")
    (folder / "queue_done.json").write_text("{}")
    assert queue.is_done("F")


def test_finished_checkpoint_reads_ultralytics_mark(scripts, tmp_path):
    import torch

    queue = scripts[1]
    torch.save({"epoch": -1}, tmp_path / "done.pt")
    torch.save({"epoch": 12}, tmp_path / "half.pt")
    (tmp_path / "broken.pt").write_bytes(b"not a checkpoint")
    assert queue.finished_checkpoint(tmp_path / "done.pt")
    assert not queue.finished_checkpoint(tmp_path / "half.pt")
    assert not queue.finished_checkpoint(tmp_path / "broken.pt")


def test_benchmark_covers_c_and_best_and_last_of_finished_runs(scripts, tmp_path):
    queue = scripts[1]
    for run, done in (("D", True), ("F", False)):
        weights = tmp_path / "prepared" / "yolo_runs" / f"pimples_{run}" / "weights"
        weights.mkdir(parents=True)
        for name in ("best.pt", "last.pt", "epoch10.pt"):
            (weights / name).write_bytes(b"x")
        if done:
            (weights.parent / "queue_done.json").write_text("{}")
    models = queue.benchmark_models()
    assert models[0] == "C=yolo_pimples_final.pt"
    assert [m.split("=")[0] for m in models[1:]] == ["D_best", "D_last"]
    line = queue.commands("benchmark")[0]
    assert "--device" in line and line.count("--model") == 3


def test_grader_and_type_steps_are_done_when_their_report_exists(scripts, tmp_path):
    queue = scripts[1]
    assert not queue.is_done("grader_b0") and not queue.is_done("type_app")
    (tmp_path / "prepared" / "severity_grader").mkdir(parents=True)
    (tmp_path / "prepared" / "severity_grader" / "report_b0.json").write_text("{}")
    (tmp_path / "prepared" / "lesion_types_app").mkdir(parents=True)
    (tmp_path / "prepared" / "lesion_types_app" / "report.json").write_text("{}")
    assert queue.is_done("grader_b0") and queue.is_done("type_app")
    assert not queue.is_done("grader_b3") and not queue.is_done("benchmark")


def test_collect_brings_back_results_but_no_datasets(scripts, tmp_path):
    queue = scripts[1]
    run = tmp_path / "prepared" / "yolo_runs" / "pimples_D" / "weights"
    run.mkdir(parents=True)
    (run / "best.pt").write_bytes(b"x")
    (tmp_path / "models").mkdir()
    (tmp_path / "models" / "severity_grader_b0.pt").write_bytes(b"x")
    (tmp_path / "prepared" / "robustness").mkdir(parents=True)
    (tmp_path / "prepared" / "robustness" / "benchmark_1.json").write_text("{}")
    (tmp_path / "prepared" / "app_faces" / "images").mkdir(parents=True)
    (tmp_path / "prepared" / "app_faces" / "images" / "a.jpg").write_bytes(b"x")
    result = queue.collect(tmp_path / "bring_back")
    back = tmp_path / "bring_back"
    assert (back / "prepared/yolo_runs/pimples_D/weights/best.pt").is_file()
    assert (back / "models/severity_grader_b0.pt").is_file()
    assert (back / "prepared/robustness/benchmark_1.json").is_file()
    assert not (back / "prepared" / "app_faces").exists()
    assert len(result["copied"]) == 3


# ---------- the USB package ----------


def test_package_never_carries_test_photos_or_labels(scripts, tmp_path):
    package = scripts[2]
    data = tmp_path / "data"
    for folder in package.FOLDERS:
        (data / folder).mkdir(parents=True)
        (data / folder / "x.txt").write_text("x")
    for name in package.FILES:
        (data / name).parent.mkdir(parents=True, exist_ok=True)
        (data / name).write_bytes(b"weights")
    images = [{"file": f"photos/{n}.jpg", "split": s, "expert_grade": "mild", "boxes": []}
              for n, s in enumerate(("train", "val", "test", "val"))]  # fmt: skip
    (data / "prepared/manifests").mkdir(parents=True)
    (data / "prepared/manifests/pimples.json").write_text(json.dumps(
        {"seed": 1, "group_sizes": {"x": 1}, "images": images}))
    (data / "sources/photos").mkdir(parents=True)
    for n in range(4):
        (data / f"sources/photos/{n}.jpg").write_bytes(b"jpg")
    target = tmp_path / "package"
    summary = package.build(data, target)
    manifest = json.loads((target / "prepared/manifests/pimples.json").read_text())
    assert {i["split"] for i in manifest["images"]} == {"train", "val"}
    assert sorted(p.name for p in (target / "sources/photos").iterdir()) == ["1.jpg", "3.jpg"]
    assert "sha256" in summary["contents"]["models/yolo26s.pt"]
    assert (target / "PACKAGE.json").is_file()
    with pytest.raises(FileExistsError):
        package.build(data, target)


# ---------- the comparison table ----------


def test_comparison_ranks_by_average_and_flags_a_clean_drop(monkeypatch):
    monkeypatch.syspath_prepend(str(SCRIPTS))
    sys.modules.pop("compare_round", None)
    import compare_round

    def model(clean, blur, shot):
        conditions = {"clean": (clean, "clean"), "out of focus 0.3%": (blur, "out of focus"),
                      "screenshot": (shot, "screenshot")}  # fmt: skip
        return {"conditions": {name: {"severity_agreement": value, "group": group, "dots_recall": 0.5}
                               for name, (value, group) in conditions.items()}}  # fmt: skip

    report = {"faces": 3, "models": {"C": model(0.70, 0.50, 0.60), "D_best": model(0.69, 0.65, 0.66),
                                     "E_best": model(0.60, 0.80, 0.70)}}  # fmt: skip
    table = compare_round.rows(report)
    assert [r["model"] for r in table] == ["E_best", "D_best", "C"]
    allowed = {r["model"]: r["allowed"] for r in table}
    assert allowed == {"E_best": False, "D_best": True, "C": True}  # E lost 10 points on clean
    assert table[1]["unseen"] == 0.66  # only the screenshot / beauty-mode conditions
