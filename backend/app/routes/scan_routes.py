from typing import Annotated

from fastapi import APIRouter, BackgroundTasks, Depends, Query, Request, Response, status
from sqlalchemy.orm import Session

from app.controllers import scan_controller
from app.core.dependencies import CurrentUser, get_db
from app.schemas.scan import NewScanOut, ScanListOut, ScanOut, ScanProgressOut
from app.services import scan_consent_service
from app.services.skin_ai.photo_checks import MAX_BYTES, PhotoRefused

router = APIRouter(prefix="/me/scans", tags=["Scans"])

DB = Annotated[Session, Depends(get_db)]


def private_answer(response: Response) -> None:
    """Never kept by a cache: the answer holds personal results and a link to the photo."""
    response.headers["Cache-Control"] = "no-store"


def consenting_user(user: CurrentUser, db: DB) -> None:
    """403 `scan_consent_required` without an agreement to the current text (screen 42)."""
    scan_consent_service.require(db, user)


async def photo_body(
    request: Request, _consent: Annotated[None, Depends(consenting_user)]
) -> bytes:
    """The request body (the photo itself), read piece by piece and refused as soon as it is too
    large, so nobody can fill the server's memory. Depends on the user AND the scan agreement:
    the body of a request without a valid token or without the agreement is never read."""
    declared = request.headers.get("content-length", "")
    if declared.isdigit() and int(declared) > MAX_BYTES:
        raise scan_controller.photo_refused(PhotoRefused("photo_too_large"))
    data = bytearray()
    async for piece in request.stream():
        data += piece
        if len(data) > MAX_BYTES:
            raise scan_controller.photo_refused(PhotoRefused("photo_too_large"))
    return bytes(data)


PHOTO_IN_DOCS = {
    "requestBody": {
        "required": True,
        "content": {
            kind: {"schema": {"type": "string", "format": "binary"}}
            for kind in ("image/jpeg", "image/png")
        },
    }
}


@router.post(
    "",
    status_code=status.HTTP_201_CREATED,
    response_model=NewScanOut,
    dependencies=[Depends(private_answer)],
    openapi_extra=PHOTO_IN_DOCS,
)
def create_scan(
    user: CurrentUser,
    db: DB,
    photo: Annotated[bytes, Depends(photo_body)],
    background: BackgroundTasks,
):
    """Scan one face photo: the request body is the JPEG or PNG file itself (at most 15 MB, the
    camera's original). 403 `scan_consent_required` before POST /me/scan-consent. 422
    `photo_refused` lists every problem of the photo in `details.problems`; 503
    `scan_unavailable` when the models or the photo storage are off."""
    return scan_controller.create(db, user, photo, background)


@router.get("", response_model=ScanListOut, dependencies=[Depends(private_answer)])
def list_scans(
    user: CurrentUser,
    db: DB,
    limit: Annotated[int, Query(ge=1, le=50)] = 20,
    before_id: Annotated[int | None, Query(ge=1, le=2**31 - 1)] = None,
):
    """The user's scans, newest first."""
    return scan_controller.list_mine(db, user, limit, before_id)


@router.get("/progress", response_model=ScanProgressOut, dependencies=[Depends(private_answer)])
def get_progress(user: CurrentUser, db: DB, days: Annotated[int, Query(ge=7, le=365)] = 90):
    """Visible spots and lines of the last `days` days (for charts) and their careful trends."""
    return scan_controller.get_progress(db, user, days)


@router.get("/{scan_id}", response_model=ScanOut, dependencies=[Depends(private_answer)])
def get_scan(scan_id: int, user: CurrentUser, db: DB):
    return scan_controller.get(db, user, scan_id)


@router.delete("/{scan_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_scan(scan_id: int, user: CurrentUser, db: DB) -> None:
    """Delete one scan and its photo (the photo is removed from the storage within minutes)."""
    scan_controller.delete(db, user, scan_id)
