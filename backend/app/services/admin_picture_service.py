"""A picture uploaded by an admin (a product, a badge): checked, made small, then stored on
Cloudinary.

A file, never a link: a server that opens any link it is given can be sent to private addresses.
The picture is decoded and written again, so only its pixels are kept (no hidden data, and a file
that only pretends to be a picture is refused).
"""

import io
import logging
import secrets

from PIL import Image, ImageOps
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.core.exceptions import AppError
from app.services import image_storage_service
from app.services.image_storage_service import ImageStorageError

logger = logging.getLogger(__name__)

MAX_BYTES = 10 * 1024 * 1024
MAX_PIXELS = 50_000_000  # a small file can unpack into a huge picture: checked before unpacking


def refused(message: str) -> AppError:
    return AppError(422, "picture_refused", message)


def prepare(file: bytes, max_side: int) -> bytes:
    try:
        with Image.open(io.BytesIO(file), formats=("JPEG", "PNG")) as picture:
            if picture.width * picture.height > MAX_PIXELS:
                raise refused("The picture has too many pixels")
            picture = ImageOps.exif_transpose(picture)
            see_through = picture.has_transparency_data
            picture = picture.convert("RGBA" if see_through else "RGB")
    except AppError:
        raise
    except Exception as error:  # a damaged file can fail in many ways inside Pillow
        raise refused("This file is not a JPEG or PNG picture") from error
    picture.thumbnail((max_side, max_side))
    picture.info.clear()
    out = io.BytesIO()
    if see_through:
        picture.save(out, "PNG", optimize=True)
    else:
        picture.save(out, "JPEG", quality=90)
    return out.getvalue()


def save(db: Session, file: bytes, *, folder: str, max_side: int) -> str:
    """Its https address; the caller puts it in the database. Always a new random name: development
    and production share one Cloudinary account, so using a name again could replace the other
    one's picture. The one before is never deleted, for the same reason."""
    picture = prepare(file, max_side)
    db.rollback()  # nothing stays open while the picture travels
    try:
        return image_storage_service.upload(
            get_settings(), picture, f"{folder}/admin-{secrets.token_hex(12)}"
        )
    except ImageStorageError as error:
        logger.error("Picture not stored: %s", error)
        raise AppError(503, "picture_unavailable", "The picture could not be stored") from error
