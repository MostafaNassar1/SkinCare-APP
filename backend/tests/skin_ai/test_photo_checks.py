"""The photo checks with made-up pictures (no real face is ever in the repository)."""

import io
from dataclasses import replace

import cv2
import numpy as np
import pytest
from PIL import Image

from app.services.skin_ai import analyzer as analyzer_module
from app.services.skin_ai import photo_checks
from app.services.skin_ai.analyzer import Analyzer
from app.services.skin_ai.faces import Face
from app.services.skin_ai.photo_checks import (
    MESSAGES,
    CheckedPhoto,
    Measures,
    PhotoRefused,
    check,
    decode,
    measure,
    problems_of,
)

GOOD = Measures(
    face_width=1000, yaw=0.1, tilt=3, blur_fine=0.2, blur_coarse=0.3, light=120, white=0.01
)  # fmt: skip


def make_face(width: float = 800, x: float = 100, y: float = 100, nose: float = 0.0) -> Face:
    """A straight face; `nose` moves the nose tip sideways, in eye distances."""
    eyes = 0.4 * width
    middle = x + width / 2
    return Face(
        x=x, y=y, width=width, height=width * 1.25, score=0.95,
        landmarks=(
            (middle - eyes / 2, y + 0.4 * width), (middle + eyes / 2, y + 0.4 * width),
            (middle + nose * eyes, y + 0.7 * width),
            (middle - eyes / 3, y + width), (middle + eyes / 3, y + width),
        ),
    )  # fmt: skip


def skin(width: int = 1000, height: int = 1250, light: int = 120) -> np.ndarray:
    """A detailed picture: fine noise around one brightness."""
    noise = np.random.default_rng(0).normal(0, 12, (height, width, 1))
    return np.clip(light + noise, 0, 255).astype(np.uint8).repeat(3, axis=2)


def as_file(picture: Image.Image, kind: str = "JPEG", **options) -> bytes:
    buffer = io.BytesIO()
    picture.save(buffer, kind, **options)
    return buffer.getvalue()


def codes(function, *args) -> list[str]:
    with pytest.raises(PhotoRefused) as refused:
        function(*args)
    assert refused.value.problems == [
        {"code": c, "message": MESSAGES[c]} for c in refused.value.codes
    ]
    return refused.value.codes


# ---------- the file ----------


@pytest.mark.parametrize(
    ("mode", "kind", "colour"),
    [("RGB", "JPEG", (200, 100, 50)), ("RGB", "PNG", (200, 100, 50)),
     ("RGBA", "PNG", (200, 100, 50, 255))],
)  # fmt: skip
def test_a_photo_is_opened_as_bgr(mode, kind, colour):
    photo = decode(as_file(Image.new(mode, (40, 30), colour), kind))
    assert photo.shape == (30, 40, 3) and photo.dtype == np.uint8
    assert np.abs(photo[15, 20].astype(int) - [50, 100, 200]).max() <= 3  # JPEG is not exact


def test_a_grey_photo_gets_three_channels():
    assert decode(as_file(Image.new("L", (40, 30), 90))).shape == (30, 40, 3)


def test_the_phone_jpeg_with_a_second_picture_is_accepted():
    picture = Image.new("RGB", (40, 30))
    data = as_file(picture, "MPO", save_all=True, append_images=[Image.new("RGB", (10, 10))])
    assert decode(data).shape == (30, 40, 3)


def test_a_sideways_photo_is_turned_upright():
    picture = Image.new("RGB", (40, 30))
    picture.paste((255, 255, 255), (0, 0, 20, 30))  # left half white
    exif = Image.Exif()
    exif[0x0112] = 6  # "turn me 90 degrees clockwise": the left side becomes the top
    photo = decode(as_file(picture, exif=exif))
    assert photo.shape == (40, 30, 3)
    assert photo[5, 15].min() > 240 and photo[35, 15].max() < 15


@pytest.mark.parametrize("kind", ["GIF", "BMP", "WEBP", "TIFF"])
def test_other_picture_types_are_refused(kind):
    assert codes(decode, as_file(Image.new("RGB", (40, 30)), kind)) == ["unsupported_photo"]


@pytest.mark.parametrize("data", [b"", b"hello", b"<svg></svg>", b"\xff\xd8\xff"])
def test_files_that_are_not_pictures_are_refused(data):
    assert codes(decode, data) == ["unsupported_photo"]


@pytest.mark.parametrize("kind", ["JPEG", "PNG"])
def test_a_cut_off_photo_is_refused(kind):
    data = as_file(Image.fromarray(skin(200, 200)), kind)
    assert codes(decode, data[: len(data) // 2]) == ["unreadable_photo"]


def test_a_file_over_the_limit_is_refused_before_it_is_opened(monkeypatch):
    monkeypatch.setattr(photo_checks, "MAX_BYTES", 10)
    monkeypatch.setattr(photo_checks.Image, "open", None)  # would crash
    assert codes(decode, b"x" * 11) == ["photo_too_large"]


def test_too_many_pixels_are_refused_before_they_are_unpacked(monkeypatch):
    monkeypatch.setattr(photo_checks, "MAX_PIXELS", 1000)
    monkeypatch.setattr(photo_checks.ImageOps, "exif_transpose", None)  # would crash
    assert codes(decode, as_file(Image.new("RGB", (40, 30)))) == ["photo_too_large"]


def test_a_decompression_bomb_is_refused(monkeypatch):
    monkeypatch.setattr(Image, "MAX_IMAGE_PIXELS", 100)  # Pillow's own limit (twice = error)
    assert codes(decode, as_file(Image.new("RGB", (40, 30)))) == ["photo_too_large"]


# ---------- the limits ----------


def test_a_good_photo_has_no_problem():
    assert problems_of(GOOD) == []


@pytest.mark.parametrize(
    ("name", "allowed", "refused", "code"),
    [
        ("face_width", 700, 699.9, "face_too_small"),
        ("yaw", 0.45, 0.46, "face_turned"),
        ("tilt", 20, 20.1, "face_turned"),
        ("blur_fine", 0.35, 0.36, "photo_blurry"),
        ("blur_coarse", 0.40, 0.41, "photo_blurry"),
        ("light", 35, 34.9, "photo_too_dark"),
        ("white", 0.15, 0.16, "photo_too_bright"),
    ],
)
def test_each_limit(name, allowed, refused, code):
    assert problems_of(replace(GOOD, **{name: allowed})) == []
    assert problems_of(replace(GOOD, **{name: refused})) == [code]


def test_every_problem_is_told_at_once():
    bad = Measures(face_width=1000, yaw=1, tilt=0, blur_fine=1, blur_coarse=1, light=10, white=0.5)
    assert problems_of(bad) == [
        "face_turned", "photo_too_dark", "photo_too_bright", "photo_blurry"
    ]  # fmt: skip


def test_a_small_face_is_asked_to_come_closer_not_to_focus():
    assert problems_of(replace(GOOD, face_width=300, blur_fine=0.9)) == ["face_too_small"]


# ---------- the measures ----------


def test_measures_of_a_made_up_face():
    m = measure(skin(), make_face())
    assert m.face_width == 800 and m.yaw == pytest.approx(0, abs=1e-9)
    assert m.light == pytest.approx(120, abs=2) and m.white == 0


@pytest.mark.parametrize("nose", [-0.6, 0.6])
def test_both_sides_count_as_turned(nose):
    assert measure(skin(), make_face(nose=nose)).yaw == pytest.approx(0.6)
    assert codes(check, skin(), [make_face(nose=nose)]) == ["face_turned"]


def test_a_profile_with_both_eyes_in_one_place_is_turned():
    face = make_face()
    eye = face.landmarks[0]
    profile = replace(face, landmarks=(eye, eye, (eye[0] + 90, eye[1]), *face.landmarks[3:]))
    assert codes(check, skin(), [profile]) == ["face_turned"]


@pytest.mark.parametrize("degrees", [-180, -90, -25, -10, 0, 10, 25, 90, 180])
def test_a_tilted_or_upside_down_face(degrees):
    """Found in the real run (Step 6.2): an upside-down face was accepted."""
    face = make_face()
    turn = cv2.getRotationMatrix2D((500, 600), degrees, 1)
    marks = tuple(tuple(turn @ [x, y, 1]) for x, y in face.landmarks)
    leaning = replace(face, landmarks=marks)
    assert measure(skin(), leaning).tilt == pytest.approx(abs(degrees), abs=1e-6)
    if abs(degrees) > 20:
        assert codes(check, skin(), [leaning]) == ["face_turned"]
    else:
        assert check(skin(), [leaning])


def test_blurring_raises_both_scores():
    sharp = measure(skin(), make_face())
    soft = measure(cv2.GaussianBlur(skin(), (0, 0), 8), make_face())
    assert soft.blur_fine > sharp.blur_fine + 0.2 and soft.blur_coarse > sharp.blur_coarse + 0.2


def test_light_does_not_change_the_blur_scores():
    """Dark skin or a dim room must not look blurry."""
    bright, dark = measure(skin(), make_face()), measure(skin() // 2, make_face())
    assert dark.blur_fine == pytest.approx(bright.blur_fine, abs=0.02)
    assert dark.blur_coarse == pytest.approx(bright.blur_coarse, abs=0.02)


def test_only_the_face_is_measured():
    photo = np.zeros((1250, 1000, 3), np.uint8)
    photo[100:1100, 100:900] = 120
    assert measure(photo, make_face()).light == 120


def test_a_face_reaching_over_the_edge_is_measured():
    m = measure(skin(), make_face(x=-50, y=-80))
    assert m.light == pytest.approx(120, abs=2)


@pytest.mark.parametrize(
    ("light", "code"), [(10, "photo_too_dark"), (252, "photo_too_bright")]
)
def test_dark_and_bright_photos(light, code):
    assert code in codes(check, np.full((1250, 1000, 3), light, np.uint8), [make_face()])


# ---------- the whole check ----------


@pytest.mark.parametrize(("count", "code"), [(0, "no_face"), (2, "several_faces")])
def test_exactly_one_face(count, code):
    assert codes(check, skin(), [make_face()] * count) == [code]


@pytest.mark.parametrize(
    ("width", "low_detail"), [(700, True), (999, True), (1000, False), (1001, False)]
)
def test_the_low_detail_note(width, low_detail):
    checked = check(skin(1300, 1500), [make_face(width)])
    assert checked.low_detail is low_detail


@pytest.mark.parametrize(
    ("score", "refused"), [(0.5, False), (0.95, False), (0.955, False), (0.97, True)]
)
def test_a_face_that_looks_better_upside_down_is_refused(score, refused):
    """Found in the real run (Step 6.2)."""
    turned = [replace(make_face(), score=score)]  # make_face() has 0.95
    if refused:
        assert codes(check, skin(), [make_face()], turned) == ["face_turned"]
    else:
        assert check(skin(), [make_face()], turned).measures.tilt == 0


def test_a_photo_within_the_size_is_not_changed():
    photo, face = skin(), make_face(800)
    checked = check(photo, [face])
    assert checked.photo is photo and checked.face == face


def test_a_large_face_is_shrunk_with_its_box_and_landmarks():
    face = make_face(2000, x=200, y=100)
    checked = check(skin(2600, 2800), [face])
    assert checked.photo.shape == (1400, 1300, 3)
    assert (checked.face.x, checked.face.y) == (100, 50)
    assert (checked.face.width, checked.face.height) == (1000, 1250)
    assert checked.face.landmarks[0] == tuple(v / 2 for v in face.landmarks[0])
    assert checked.measures.face_width == 2000 and checked.low_detail is False


def test_messages_never_promise_or_diagnose():
    for message in MESSAGES.values():
        for word in ("healthy", "disease", "diagnos", "cure", "pimple"):
            assert word not in message.lower()


def test_the_analyzer_opens_finds_and_checks(tmp_path, monkeypatch):
    from tests.skin_ai.test_skin_ai import make_folder

    make_folder(tmp_path)
    monkeypatch.setattr(analyzer_module, "open_session", lambda path, threads: None)
    analyzer = Analyzer(str(tmp_path), threads=1)
    monkeypatch.setattr(analyzer, "find_faces", lambda photo: [make_face()])
    data = as_file(Image.fromarray(skin()), quality=95)
    checked = analyzer.check_photo(data)
    assert isinstance(checked, CheckedPhoto) and checked.low_detail is True
    # the second look is at the photo turned upside down
    photo = decode(data)
    upright = cv2.rotate(photo, cv2.ROTATE_180)
    monkeypatch.setattr(
        analyzer, "find_faces",
        lambda p: [replace(make_face(), score=0.99 if np.array_equal(p, upright) else 0.8)],
    )  # fmt: skip
    assert codes(analyzer.check_photo, data) == ["face_turned"]
    monkeypatch.setattr(analyzer, "find_faces", lambda photo: [])
    assert codes(analyzer.check_photo, data) == ["no_face"]
    assert analyzer.check_photo.__self__._lock.acquire(blocking=False)  # freed after a refusal
