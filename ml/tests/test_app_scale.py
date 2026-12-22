"""Run D's training data: app-scale views with random damage (Phase 3 Step 7.2)."""

import json
import random

import cv2
import numpy as np
import pytest

from skincare_ml import app_scale
from skincare_ml.app_scale import (
    SMALLEST_FACE,
    STORE_FACE_WIDTH,
    app_view,
    draw_face_width,
    export_app_scale,
    normalised_xywh_to_xyxy,
    random_damage,
    xyxy_to_normalised_xywh,
)
from skincare_ml.yolo_tiles import TILE


def grey_with_dots(width, height, boxes):
    """A grey picture with a pure red square in every box (RGB)."""
    picture = np.full((height, width, 3), 128, np.uint8)
    for x1, y1, x2, y2 in boxes:
        picture[int(y1) : int(y2), int(x1) : int(x2)] = (255, 0, 0)
    return picture


def test_face_widths_stay_between_the_smallest_face_and_the_app_size():
    rng = random.Random(1)
    widths = [draw_face_width(rng) for _ in range(5000)]
    assert min(widths) >= SMALLEST_FACE
    assert max(widths) <= 1050
    near_app = sum(950 <= w <= 1050 for w in widths) / len(widths)
    small = sum(w < 630 for w in widths) / len(widths)
    assert 0.45 <= near_app <= 0.62  # 45% drawn there + part of the log-uniform range
    assert 0.2 <= small <= 0.35  # screenshots and far-away faces are well represented


def test_damage_keeps_the_picture_size_and_type_and_always_changes_something():
    picture = np.random.default_rng(0).integers(0, 255, (300, 200, 3), dtype=np.uint8)
    rng = random.Random(3)
    for _ in range(30):
        out, applied = random_damage(picture, 1000, rng)
        assert out.shape == picture.shape and out.dtype == np.uint8
        assert applied
        assert not {"screenshot", "beauty mode"} & set(applied)  # never trained on, on purpose
    assert np.array_equal(picture, np.random.default_rng(0).integers(0, 255, (300, 200, 3),
                                                                     dtype=np.uint8))  # fmt: skip


def test_damage_is_repeatable_with_the_same_seed():
    picture = np.random.default_rng(0).integers(0, 255, (120, 120, 3), dtype=np.uint8)
    a, names_a = random_damage(picture, 800, random.Random("x"))
    b, names_b = random_damage(picture, 800, random.Random("x"))
    assert names_a == names_b and np.array_equal(a, b)


def test_every_kind_of_damage_is_used():
    picture = np.full((64, 64, 3), 128, np.uint8)
    rng = random.Random(5)
    seen = set()
    for _ in range(300):
        seen.update(random_damage(picture, 1000, rng)[1])
    assert seen == {"out of focus", "shaking", "noise", "low light", "exposure", "jpeg"}


def test_damage_never_shifts_the_colour_of_a_red_spot_towards_another_hue():
    picture = grey_with_dots(200, 200, [[80, 80, 120, 120]])
    rng = random.Random(9)
    for _ in range(20):
        out, _ = random_damage(picture, 1000, rng)
        r, g, b = out[95:105, 95:105].reshape(-1, 3).mean(axis=0)
        assert r > g + 40 and r > b + 40  # still red


def test_a_big_crop_gives_one_tile_and_the_boxes_follow_the_pimples():
    # a 1,100 px face in a 1,540 px crop with five red pimples
    boxes = np.array([[100, 100, 130, 130], [700, 700, 740, 740], [1400, 200, 1440, 240],
                      [300, 1300, 330, 1330], [760, 300, 790, 330]], float)  # fmt: skip
    picture = grey_with_dots(1540, 1540, boxes)
    rng = random.Random(11)
    for _ in range(40):
        view, moved, face_width, applied = app_view(picture, boxes, 1100, rng, damage=False)
        assert applied == []
        assert view.shape[0] <= TILE and view.shape[1] <= TILE
        assert SMALLEST_FACE - 1 <= face_width <= 1050
        for x1, y1, x2, y2 in moved:
            assert 0 <= x1 < x2 <= view.shape[1] and 0 <= y1 < y2 <= view.shape[0]
            centre = view[int((y1 + y2) / 2), int((x1 + x2) / 2)]
            assert centre[0] > 200 and centre[1] < 60  # the box is on a red pimple


def test_pimples_shrink_with_the_face():
    boxes = np.array([[500, 500, 540, 540]], float)
    picture = grey_with_dots(1000, 1000, boxes)
    rng = random.Random(2)
    for _ in range(20):
        view, moved, face_width, _ = app_view(picture, boxes, 1000, rng, damage=False)
        if len(moved):
            side = moved[0, 2] - moved[0, 0]
            assert side == pytest.approx(40 * face_width / 1000, abs=1.5)


def test_a_small_face_is_never_enlarged():
    boxes = np.array([[50, 50, 60, 60]], float)
    picture = grey_with_dots(500, 600, boxes)
    rng = random.Random(4)
    for _ in range(20):
        view, moved, face_width, _ = app_view(picture, boxes, 350, rng, damage=False)
        assert view.shape[0] <= 600 and view.shape[1] <= 500
        assert face_width <= 350


def test_about_seventy_percent_of_views_are_damaged():
    picture = np.full((200, 200, 3), 128, np.uint8)
    rng = random.Random(7)
    damaged = sum(bool(app_view(picture, np.zeros((0, 4)), 300, rng)[3]) for _ in range(1000))
    assert 0.64 <= damaged / 1000 <= 0.76


def test_box_formats_round_trip():
    boxes = np.array([[10, 20, 50, 80], [0, 0, 100, 40]], float)
    back = normalised_xywh_to_xyxy(xyxy_to_normalised_xywh(boxes, 200, 100), 200, 100)
    assert np.allclose(back, boxes, atol=1e-3)


def write_photo(path, width, height, boxes):
    cv2.imwrite(str(path), grey_with_dots(width, height, boxes)[:, :, ::-1])


def test_export_writes_train_faces_val_tiles_and_skips_test_and_faceless(tmp_path):
    sources, out = tmp_path / "sources", tmp_path / "out"
    sources.mkdir()
    write_photo(sources / "a.jpg", 3000, 3000, [[1500, 1500, 1540, 1540]])
    write_photo(sources / "b.jpg", 3000, 3000, [[1200, 1200, 1250, 1250]])
    write_photo(sources / "c.jpg", 3000, 3000, [])
    write_photo(sources / "d.jpg", 800, 800, [])
    manifest = {"images": [
        {"file": "a.jpg", "split": "train", "boxes": [{"box": [1500, 1500, 1540, 1540]}]},
        {"file": "b.jpg", "split": "val", "boxes": [{"box": [1200, 1200, 1250, 1250]}]},
        {"file": "c.jpg", "split": "test", "boxes": []},
        {"file": "d.jpg", "split": "train", "boxes": []},
    ]}  # fmt: skip
    faces = {"a.jpg": [800, 800, 1400, 1400], "b.jpg": [500, 500, 2000, 2000],
             "c.jpg": [500, 500, 2000, 2000]}  # d.jpg: no face found  # fmt: skip
    counts = export_app_scale(manifest, faces, sources, out)
    assert counts["train"] == {"faces": 1, "boxes": 1, "no_face": 1}
    assert counts["val"]["no_face"] == 0 and counts["val"]["boxes"] >= 1
    widths = json.loads((out / "faces.json").read_text())
    assert list(widths) == ["a"] and widths["a"] == pytest.approx(STORE_FACE_WIDTH, abs=0.5)
    crop = cv2.imread(str(out / "images" / "train" / "a.jpg"))
    assert crop.shape[1] == pytest.approx(1.4 * STORE_FACE_WIDTH, abs=2)
    label = np.array((out / "labels" / "train" / "a.txt").read_text().split(), float)
    box = normalised_xywh_to_xyxy(label[1:], crop.shape[1], crop.shape[0])[0]
    assert crop[int((box[1] + box[3]) / 2), int((box[0] + box[2]) / 2)][2] > 200  # BGR red
    val_tiles = sorted(p.name for p in (out / "images" / "val").iterdir())
    assert val_tiles and all(n.startswith("b_") for n in val_tiles)
    for tile in (out / "images" / "val").iterdir():
        assert max(cv2.imread(str(tile)).shape[:2]) <= TILE
    assert not any("c" in p.stem.split("_")[0] for p in (out / "images").rglob("*.jpg"))
    with pytest.raises(FileExistsError):
        export_app_scale(manifest, faces, sources, out)


def test_the_training_dataset_gives_ultralytics_valid_views(tmp_path):
    pytest.importorskip("ultralytics")
    from ultralytics.cfg import get_cfg

    sources, out = tmp_path / "sources", tmp_path / "out"
    sources.mkdir()
    images, faces = [], {}
    for n in range(4):
        boxes = [[1300 + 40 * n, 1400, 1340 + 40 * n, 1440], [900, 1000, 930, 1030]]
        write_photo(sources / f"p{n}.jpg", 3000, 3000, boxes)
        images.append({"file": f"p{n}.jpg", "split": "train", "boxes": [{"box": b} for b in boxes]})
        faces[f"p{n}.jpg"] = [600, 600, 1800, 1800]
    export_app_scale({"images": images}, faces, sources, out)

    hyp = get_cfg(overrides={"imgsz": 320, "mosaic": 1.0, "scale": 0.25})
    dataset = app_scale.app_scale_dataset_class()(
        img_path=str(out / "images" / "train"), imgsz=320, batch_size=2, augment=True, hyp=hyp,
        rect=False, cache=None, stride=32, pad=0.0, data={"names": {0: "pimple"}, "channels": 3},
        task="detect",
    )  # fmt: skip
    random.seed(0)
    for index in range(len(dataset)):
        label = dataset.get_image_and_label(index)
        assert max(label["img"].shape[:2]) == 320
        assert label["instances"].bboxes.size == 0 or (
            (label["instances"].bboxes >= 0).all() and (label["instances"].bboxes <= 1).all()
        )
    sample = dataset[0]  # through mosaic and Ultralytics' own augmentations
    assert tuple(sample["img"].shape) == (3, 320, 320)
    assert len(dataset.buffer) > 0


def test_repeats_show_every_face_several_times_per_epoch(tmp_path):
    pytest.importorskip("ultralytics")
    from ultralytics.cfg import get_cfg

    sources, out = tmp_path / "sources", tmp_path / "out"
    sources.mkdir()
    images, faces = [], {}
    for n in range(3):
        boxes = [[1300, 1400, 1340, 1440]]
        write_photo(sources / f"p{n}.jpg", 3000, 3000, boxes)
        images.append({"file": f"p{n}.jpg", "split": "train", "boxes": [{"box": b} for b in boxes]})
        faces[f"p{n}.jpg"] = [600, 600, 1800, 1800]
    export_app_scale({"images": images}, faces, sources, out)
    hyp = get_cfg(overrides={"imgsz": 320, "mosaic": 1.0, "scale": 0.25})
    dataset = app_scale.app_scale_dataset_class(repeats=3)(
        img_path=str(out / "images" / "train"), imgsz=320, batch_size=2, augment=True, hyp=hyp,
        rect=False, cache=None, stride=32, pad=0.0, data={"names": {0: "pimple"}, "channels": 3},
        task="detect",
    )  # fmt: skip
    assert len(dataset) == 9 and len(dataset.labels) == 3
    random.seed(0)
    label = dataset.get_image_and_label(7)  # face 7 % 3 = 1, a new view of it
    assert label["im_file"] == dataset.im_files[1]
    assert all(index < 3 for index in dataset.buffer)  # mosaic partners are real faces
    with pytest.raises(ValueError):
        app_scale.app_scale_dataset_class(repeats=0)
