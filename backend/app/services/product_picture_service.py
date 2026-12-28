"""A product picture uploaded by an admin: checked, made small, then stored on Cloudinary.

A file, never a link: a server that opens any link it is given can be sent to private addresses.
The picture is decoded and written again, so only its pixels are kept (no hidden data, and a file
that only pretends to be a picture is refused).
"""

import io
import secrets

from PIL import Image, ImageOps

from app.core.config import Settings
from app.services import image_storage_service

MAX_BYTES = 10 * 1024 * 1024
MAX_PIXELS = 50_000_000  # a small file can unpack into a huge picture: checked before unpacking
MAX_SIDE = 800  # as the catalogue's own pictures
FOLDER = "skincare/products"


class PictureRefused(ValueError):
    pass


def prepare(file: bytes) -> bytes:
    try:
        with Image.open(io.BytesIO(file), formats=("JPEG", "PNG")) as picture:
            if picture.width * picture.height > MAX_PIXELS:
                raise PictureRefused("The picture has too many pixels")
            picture = ImageOps.exif_transpose(picture)
            see_through = picture.has_transparency_data
            picture = picture.convert("RGBA" if see_through else "RGB")
    except PictureRefused:
        raise
    except Exception as error:  # a damaged file can fail in many ways inside Pillow
        raise PictureRefused("This file is not a JPEG or PNG picture") from error
    picture.thumbnail((MAX_SIDE, MAX_SIDE))
    picture.info.clear()
    out = io.BytesIO()
    if see_through:
        picture.save(out, "PNG", optimize=True)
    else:
        picture.save(out, "JPEG", quality=90)
    return out.getvalue()


def store(settings: Settings, picture: bytes) -> str:
    """Its https address. Always a new random name: development and production share one Cloudinary
    account, so using a name again could replace the other one's picture."""
    return image_storage_service.upload(
        settings, picture, f"{FOLDER}/admin-{secrets.token_hex(12)}"
    )
