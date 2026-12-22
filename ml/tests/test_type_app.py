"""The lesion-type model at the app's scale (Phase 3 Step 7.5)."""

import random

import numpy as np

from skincare_ml.type_app import neighbourhood, type_view
from skincare_ml.type_model import SIZE


def face_with_spot():
    face = np.full((1500, 1500, 3), 128, np.uint8)
    face[700:730, 700:730] = (250, 30, 30)
    return face, [700.0, 700.0, 730.0, 730.0]


def test_the_neighbourhood_holds_the_largest_close_up_and_the_box():
    face, box = face_with_spot()
    patch, moved = neighbourhood(face, box, 1100.0)
    # smallest drawn face 400 px of 1,100: a 64 px close-up there is 176 px here, + 25%
    assert patch.shape[0] == patch.shape[1] >= 64 * 1100 / 400 * 1.25 - 1
    x1, y1, x2, y2 = (int(v) for v in moved)
    assert (patch[(y1 + y2) // 2, (x1 + x2) // 2] == (250, 30, 30)).all()


def test_close_ups_are_the_model_size_red_stays_red_and_damage_is_repeatable():
    face, box = face_with_spot()
    patch, moved = neighbourhood(face, box, 1100.0)
    clean = np.asarray(type_view(patch, moved, 1100.0, None, False))
    assert clean.shape == (SIZE, SIZE, 3)
    middle = clean[SIZE // 2, SIZE // 2]
    assert middle[0] > 180 and middle[1] < 90  # the spot is in the middle and still red
    a = np.asarray(type_view(patch, moved, 1100.0, random.Random(3), True))
    b = np.asarray(type_view(patch, moved, 1100.0, random.Random(3), True))
    assert np.array_equal(a, b)
