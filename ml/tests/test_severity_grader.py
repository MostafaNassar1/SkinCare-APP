"""The severity grader (Phase 3 Step 7.4)."""

import math
import random

import numpy as np
import pytest
import torch

from skincare_ml.severity_grader import (
    Grader,
    class_weights,
    cosine_lr,
    grader_view,
    level_index,
    loss_of,
    scores,
    soft_target,
    to_tensor,
)


def test_levels_and_soft_targets():
    assert level_index("very_severe") == level_index("severe") == 2
    assert level_index("mild") == 0
    for index in range(3):
        target = soft_target(index)
        assert target.sum() == pytest.approx(1.0) and target.argmax() == index
    assert soft_target(0)[2] == 0 and soft_target(1)[0] == soft_target(1)[2] > 0


def test_views_have_the_input_size_and_the_clean_view_never_changes():
    face = np.random.default_rng(0).integers(0, 255, (1400, 1300, 3), dtype=np.uint8)
    clean = grader_view(face, 1000.0, 128, None, False)
    assert clean.shape == (128, 128, 3) and clean.dtype == np.uint8
    assert np.array_equal(clean, grader_view(face, 1000.0, 128, None, False))
    a = grader_view(face, 1000.0, 128, random.Random(5), True)
    b = grader_view(face, 1000.0, 128, random.Random(5), True)
    assert np.array_equal(a, b)  # the fixed damaged validation views are repeatable
    assert to_tensor(clean).shape == (3, 128, 128)


def test_the_network_gives_three_level_scores_and_a_count():
    model = Grader("b0", pretrained=False).eval()
    with torch.no_grad():
        levels, counts = model(torch.zeros(2, 3, 64, 64))
    assert levels.shape == (2, 3) and counts.shape == (2,)


def test_loss_works_with_and_without_known_counts():
    levels, counts = torch.zeros(2, 3, requires_grad=True), torch.zeros(2, requires_grad=True)
    target = torch.tensor(np.stack([soft_target(0), soft_target(2)]))
    weight = torch.tensor([1.0, 3.0])
    with_counts = loss_of(levels, counts, target, weight, torch.tensor([3.0, float("nan")]))
    without = loss_of(levels, counts, target, weight, torch.tensor([float("nan")] * 2))
    assert math.isfinite(with_counts.item()) and math.isfinite(without.item())
    assert with_counts.item() > without.item()  # the count error adds to the loss
    with_counts.backward()


def test_scores_class_weights_and_learning_rate():
    result = scores([0, 1, 2, 2], np.array([[0.9, 0.1, 0], [0.2, 0.7, 0.1], [0, 0.4, 0.6], [0.5, 0.3, 0.2]]))
    assert result["agreement"] == 0.75
    assert result["balanced_accuracy"] == pytest.approx((1 + 1 + 0.5) / 3, abs=1e-4)
    assert result["expert_to_grader"]["severe"] == {"mild": 1, "moderate": 0, "severe": 1}
    weights = class_weights([0, 0, 0, 1, 2])
    assert weights[2] > weights[0]  # the rare severe faces count more
    assert cosine_lr(0, 100, 10, 1.0) == pytest.approx(0.1)
    assert cosine_lr(10, 100, 10, 1.0) == pytest.approx(1.0)
    assert cosine_lr(100, 100, 10, 1.0) == pytest.approx(0.0)
