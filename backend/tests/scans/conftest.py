from dataclasses import dataclass, field
from datetime import datetime

import numpy as np
import pytest
from pydantic import SecretStr
from sqlalchemy.orm import Session

from app.controllers import scan_controller
from app.core.config import get_settings
from app.models import ScanConsent, User
from app.services import scan_consent_service, scan_photo_storage
from app.services.image_storage_service import ImageStorageError
from app.services.skin_ai.analyzer import Analysis, Spot
from app.services.skin_ai.faces import Face
from app.services.skin_ai.photo_checks import CheckedPhoto, Measures, PhotoRefused
from app.services.skin_ai.wrinkles import Placement, model_input
from tests.skin_ai.test_skin_ai import PIMPLES, WRINKLES

FACE = Face(x=300, y=600, width=1000, height=1200, score=0.95)
PHOTO = np.full((2200, 1700, 3), 128, np.uint8)
# the kept area with the wrinkle margins: left 100, top 0, right 1500, bottom 2040
KEPT_WIDTH, KEPT_HEIGHT = 1400, 2040


def spot(x=800.0, y=1200.0, size=20.0, confidence=0.5, type="papule", sure=0.9, shown=None) -> Spot:
    half = size / 2
    return Spot(
        box=(x - half, y - half, x + half, y + half),
        confidence=confidence,
        shown=confidence >= 0.2 if shown is None else shown,
        type=type,
        type_confidence=sure,
    )


def placement() -> Placement:
    return model_input(PHOTO, FACE, WRINKLES)[1]


def analysis(spots=(), percent=0.0, level=None, marks=None) -> Analysis:
    return Analysis(
        model_version="test-1",
        face=FACE,
        spots=list(spots),
        wrinkle_percent=percent,
        wrinkle_level=level,
        wrinkle_confidence=0.8 if level else 0.0,
        wrinkle_marks=np.zeros((512, 512), bool) if marks is None else marks,
        wrinkle_placement=placement(),
        seconds={"pimples": 1.0},
    )


@dataclass
class FakeAnalyzer:
    """Accepts any photo and answers `result` (or refuses with `refuse` codes)."""

    result: Analysis = field(default_factory=analysis)
    refuse: tuple[str, ...] = ()
    low_detail: bool = False
    photos: list[bytes] = field(default_factory=list)
    settings: dict = field(default_factory=lambda: {"pimples": PIMPLES, "wrinkles": WRINKLES})

    def check_photo(self, data: bytes) -> CheckedPhoto:
        self.photos.append(data)
        if self.refuse:
            raise PhotoRefused(*self.refuse)
        measures = Measures(1200, 0.0, 0.0, 0.2, 0.3, 120.0, 0.0)
        return CheckedPhoto(PHOTO, FACE, measures, self.low_detail)

    def analyze(self, photo, face) -> Analysis:
        return self.result


@dataclass
class FakeStorage:
    photos: dict[str, bytes] = field(default_factory=dict)
    fail: bool = False

    def upload(self, settings, jpeg: bytes, public_id: str) -> None:
        if self.fail:
            raise ImageStorageError("down")
        self.photos[public_id] = jpeg

    def delete(self, settings, public_id: str) -> None:
        if self.fail:
            raise ImageStorageError("down")
        self.photos.pop(public_id, None)

    def link(self, settings, public_id: str, expires_at: datetime) -> str:
        return f"https://storage.test/{public_id}?until={int(expires_at.timestamp())}"


@pytest.fixture
def ai(monkeypatch) -> FakeAnalyzer:
    fake = FakeAnalyzer()
    monkeypatch.setattr(scan_controller, "get_analyzer", lambda: fake)
    return fake


@pytest.fixture
def storage(monkeypatch) -> FakeStorage:
    fake = FakeStorage()
    for name in ("upload", "delete", "link"):
        monkeypatch.setattr(scan_photo_storage, name, getattr(fake, name))
    settings = get_settings()
    monkeypatch.setattr(settings, "cloudinary_cloud_name", "test")
    monkeypatch.setattr(settings, "cloudinary_api_key", "test")
    monkeypatch.setattr(settings, "cloudinary_api_secret", SecretStr("s"))
    return fake


@pytest.fixture(autouse=True)
def agreed(db: Session, app_user: User) -> None:
    """The scan tests start after screen 42: the user agreed to the current text (the agreement
    itself is tested in tests/consent/)."""
    db.add(ScanConsent(user_id=app_user.id, version=scan_consent_service.VERSION))
    db.flush()


@pytest.fixture
def scan(client, user_headers, ai, storage):
    """Send one photo; returns the response."""

    def send(data: bytes = b"photo", headers=None):
        return client.post("/me/scans", content=data, headers=headers or user_headers)

    return send


@pytest.fixture
def other_headers(db: Session) -> dict[str, str]:
    from app.core.security import create_access_token

    user = User(full_name="Other", email="other@example.com", password_hash="x",
                email_verified=True)  # fmt: skip
    db.add(user)
    db.flush()
    db.add(ScanConsent(user_id=user.id, version=scan_consent_service.VERSION))
    db.flush()
    return {"Authorization": f"Bearer {create_access_token(user.id, 'user')}"}
