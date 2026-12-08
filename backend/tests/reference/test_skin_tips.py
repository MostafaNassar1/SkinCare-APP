"""GET /skin-tips: short, general tips for everyone (screen 30), served by the server."""

import re

from fastapi.testclient import TestClient

from app.services.skin_tips_service import TIPS

# the app's wording rules (CLAUDE.md): visible concerns only, never disease / diagnosis / cure /
# medicine, never "healthy skin", no promises
FORBIDDEN = re.compile(
    r"\b(disease|diagnos\w*|cure\w*|treat(s|ed)? your|medicine|medication|prescri\w*|"
    r"healthy skin|guarantee\w*|acne-free|clear skin)\b",
    re.IGNORECASE,
)


def test_public_and_in_order(client: TestClient):
    response = client.get("/skin-tips")  # no login: general advice, nothing personal

    assert response.status_code == 200
    body = response.json()
    assert [t["id"] for t in body] == [t.id for t in TIPS]
    assert body[0] == {
        "id": "sunscreen",
        "title": "Sunscreen",
        "accent": "every morning",
        "text": "Even on cloudy days, as the last step of your morning routine.",
    }


def test_the_order_of_a_routine_is_a_tip():
    # the student's request (2026-12-08): cleanser -> serum -> moisturizer -> sunscreen
    order = next(t for t in TIPS if t.id == "routine-order")
    words = ["Cleanser", "serum", "moisturizer", "sunscreen"]
    positions = [order.text.index(w) for w in words]
    assert positions == sorted(positions)


def test_ids_are_unique_and_texts_short():
    assert len({t.id for t in TIPS}) == len(TIPS)
    for tip in TIPS:
        assert tip.title and tip.text.endswith(".")
        assert len(tip.title) <= 30 and len(tip.text) <= 100, tip.id


def test_the_wording_rules_are_kept():
    for tip in TIPS:
        words = " ".join(filter(None, (tip.title, tip.accent, tip.text)))
        assert not FORBIDDEN.search(words), tip.id
