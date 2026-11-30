"""The private scan photos on Cloudinary ("authenticated": a link without our signature is refused).

The app gets a link signed by us that expires. Names are random: they tell nothing about the user.
"""

import secrets
from datetime import datetime

import cloudinary
import cloudinary.exceptions
import cloudinary.uploader
import cloudinary.utils

from app.core.config import Settings
from app.services.image_storage_service import ImageStorageError, is_configured

FOLDER = "skincare-app/scans"
PRIVATE = {"type": "authenticated", "resource_type": "image"}
TIMEOUT_SECONDS = 30


def new_public_id() -> str:
    return f"{FOLDER}/{secrets.token_hex(16)}"


def upload(settings: Settings, jpeg: bytes, public_id: str) -> None:
    account = _account(settings)
    try:
        cloudinary.uploader.upload(
            jpeg, public_id=public_id, overwrite=False, timeout=TIMEOUT_SECONDS,
            **PRIVATE, **account,
        )  # fmt: skip
    except cloudinary.exceptions.Error as error:
        raise ImageStorageError(f"upload failed: {error}") from error


def delete(settings: Settings, public_id: str) -> None:
    """Also succeeds when the photo does not exist (any more)."""
    account = _account(settings)
    try:
        answer = cloudinary.uploader.destroy(
            public_id, invalidate=True, timeout=TIMEOUT_SECONDS, **PRIVATE, **account
        )
    except cloudinary.exceptions.Error as error:
        raise ImageStorageError(f"deletion failed: {error}") from error
    if answer.get("result") not in ("ok", "not found"):
        raise ImageStorageError(f"deletion failed: {answer.get('result')}")


def link(settings: Settings, public_id: str, expires_at: datetime) -> str | None:
    """A link that works until `expires_at` (None when Cloudinary is not configured)."""
    if not is_configured(settings):
        return None
    return cloudinary.utils.private_download_url(
        public_id, "jpg", expires_at=int(expires_at.timestamp()), **PRIVATE, **_account(settings)
    )


def _account(settings: Settings) -> dict[str, str]:
    if not is_configured(settings):
        raise ImageStorageError("Cloudinary is not configured (CLOUDINARY_* in .env)")
    return {
        "cloud_name": settings.cloudinary_cloud_name,
        "api_key": settings.cloudinary_api_key,
        "api_secret": settings.cloudinary_api_secret.get_secret_value(),
    }
