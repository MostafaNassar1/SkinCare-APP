"""A product picture uploaded by an admin. Nothing is ever sent to Cloudinary here."""

import io

import pytest
from PIL import Image
from sqlalchemy import func, select

from app.controllers import admin_products_controller
from app.models import AuditLog, Product
from app.routes import admin_content_routes
from app.services import image_storage_service, product_picture_service
from app.services.image_storage_service import ImageStorageError
from tests.admin.conftest import headers


def picture(kind="JPEG", size=(1600, 1200), mode="RGB", color="red", **options) -> bytes:
    out = io.BytesIO()
    Image.new(mode, size, color).save(out, kind, **options)
    return out.getvalue()


@pytest.fixture
def product(db) -> Product:
    return db.scalar(select(Product).order_by(Product.id).limit(1))


@pytest.fixture
def cloud(monkeypatch) -> list[tuple[bytes, str]]:
    """What would have been stored: (file, name)."""
    stored = []

    def upload(settings, file, public_id):
        stored.append((file, public_id))
        return f"https://res.cloudinary.com/x/{public_id}.jpg"

    monkeypatch.setattr(image_storage_service, "upload", upload)
    return stored


@pytest.fixture
def send(client, moderator, product):
    return lambda file, product_id=None: client.put(
        f"/admin/products/{product_id or product.id}/picture",
        content=file, headers=headers(moderator),
    )  # fmt: skip


def opened(file: bytes) -> Image.Image:
    return Image.open(io.BytesIO(file))


def test_a_picture_is_stored_and_shown(db, send, cloud, product, moderator):
    before = product.image_url
    answer = send(picture())
    assert answer.status_code == 200
    ((file, name),) = cloud
    assert answer.json()["image_url"] == f"https://res.cloudinary.com/x/{name}.jpg"
    assert (opened(file).format, opened(file).size) == ("JPEG", (800, 600))
    db.expire_all()
    assert product.image_url == answer.json()["image_url"]
    assert product.image_source_url == product.source_url
    entry = db.scalar(select(AuditLog))
    assert (entry.action, entry.admin_id, entry.target_id) == (
        "product.picture_changed", moderator.id, product.id,
    )  # fmt: skip
    assert entry.details["before"] == {"image_url": before}
    assert entry.details["after"] == {"image_url": product.image_url}


def test_a_name_is_never_used_twice(send, cloud):
    """Development and production share the account: a used name could replace a live picture."""
    send(picture()), send(picture())
    names = {name for _, name in cloud}
    assert len(names) == 2
    assert all(name.startswith("skincare/products/admin-") for name in names)


def test_only_the_pixels_are_kept(send, cloud):
    exif = Image.Exif()
    exif[0x010E] = "SECRET-NOTE"  # description
    exif[0x0112] = 6  # taken with the phone turned
    send(picture(exif=exif, comment=b"SECRET-COMMENT") + b"SECRET-TAIL")
    ((file, _),) = cloud
    assert b"SECRET" not in file
    assert opened(file).size == (600, 800)  # turned upright


def test_a_transparent_background_stays_transparent(send, cloud):
    assert send(picture("PNG", mode="RGBA", color=(255, 0, 0, 0))).status_code == 200
    ((file, _),) = cloud
    assert (opened(file).format, opened(file).getpixel((0, 0))[3]) == ("PNG", 0)


def test_a_small_picture_is_not_made_bigger(send, cloud):
    send(picture("PNG", size=(300, 200)))
    assert opened(cloud[0][0]).size == (300, 200)


@pytest.mark.parametrize(
    "file",
    [b"", b"<svg onload='alert(1)'/>", b"\xff\xd8\xff\xe0 not really", picture("GIF", mode="P",
     color=0), picture("PNG")[:200]],
    ids=["empty", "svg", "fake jpeg", "gif", "cut off"],
)  # fmt: skip
def test_what_is_not_a_picture_is_refused(db, send, cloud, file):
    refused = send(file)
    assert (refused.status_code, refused.json()["error"]["code"]) == (422, "picture_refused")
    assert cloud == [] and db.scalar(select(func.count(AuditLog.id))) == 0


def test_a_small_file_that_unpacks_into_a_huge_picture(send, cloud, monkeypatch):
    monkeypatch.setattr(product_picture_service, "MAX_PIXELS", 1_000_000)
    assert "pixels" in send(picture()).json()["error"]["message"]
    assert cloud == []


def test_a_file_that_is_too_large(send, cloud, monkeypatch):
    monkeypatch.setattr(admin_content_routes, "MAX_BYTES", 1000)
    refused = send(b"x" * 1001)
    assert refused.status_code == 422 and "10 MB" in refused.json()["error"]["message"]
    # sent in pieces, without saying its size first
    assert "10 MB" in send(iter([b"x" * 600, b"x" * 600])).json()["error"]["message"]
    assert cloud == []


def test_the_storage_is_down(db, send, product, monkeypatch):
    before = product.image_url

    def down(*args):
        raise ImageStorageError("secret details")

    monkeypatch.setattr(image_storage_service, "upload", down)
    answer = send(picture())
    assert (answer.status_code, answer.json()["error"]["code"]) == (503, "picture_unavailable")
    assert "secret" not in answer.text
    db.expire_all()
    assert product.image_url == before


def test_who_and_which(client, user_headers, send, cloud, product):
    url = f"/admin/products/{product.id}/picture"
    assert client.put(url, content=picture()).status_code == 401
    assert client.put(url, content=picture(), headers=user_headers).status_code == 401
    missing = send(picture(), 999_999)
    assert (missing.status_code, missing.json()["error"]["code"]) == (404, "product_not_found")
    assert cloud == []


def test_no_transaction_is_open_while_the_picture_travels(db, send, monkeypatch):
    order = []
    rollback, lock = db.rollback, admin_products_controller.ingredient_repository.lock_safety_data
    monkeypatch.setattr(db, "rollback", lambda: (order.append("closed"), rollback()))
    monkeypatch.setattr(
        image_storage_service, "upload",
        lambda *a: order.append("upload") or "https://res.cloudinary.com/x.jpg",
    )  # fmt: skip
    monkeypatch.setattr(
        admin_products_controller.ingredient_repository, "lock_safety_data",
        lambda session: (order.append("lock"), lock(session)),
    )  # fmt: skip
    assert send(picture()).status_code == 200
    assert order[:3] == ["closed", "upload", "lock"]
