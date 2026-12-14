"""The face-scan agreement (screen 42): its text, and whether a user agreed to it.

Recorded on the server (decision B, 2026-12-02): who agreed, when, to which VERSION of the text.
Changing what the text promises = raise VERSION, so everyone is asked again before the next scan.
Withdrawing stops new scans; scans already taken stay until the user deletes them (choice B,
2026-12-14). The texts are served to the app (it hard-codes none); approved by the student
2026-12-14.
Wording rules: visible concerns only, never a diagnosis.
"""

from dataclasses import dataclass
from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import ScanConsent, User
from app.repositories import scan_consent_repository

VERSION = 1


@dataclass(frozen=True)
class ConsentText:
    title: str
    intro: str
    points: tuple[str, ...]
    agreement: str  # the sentence the button confirms
    agree_label: str
    withdraw_note: str  # shown before withdrawing


TEXT = ConsentText(
    title="Before your first scan",
    intro=(
        "The scan looks at a photo of your face and points out visible skin concerns. Here is "
        "what happens to your photo."
    ),
    points=(
        "Your photo is sent to the SkinCare server and stored privately with Cloudinary, our "
        "photo storage. Only you can see it, in the app.",
        "On its way, the photo passes through ngrok, the service that connects the app to the "
        "server.",
        "The scan results (visible spots, fine lines and the concerns found) are kept to build "
        "your routine and show your progress.",
        "Your photos are never shared, never sold and never used to train the AI.",
        "You can delete any scan at any time. Deleting your account deletes all of them.",
        "You can withdraw this agreement in your profile. You won't be able to scan, and the "
        "scans you already took stay until you delete them.",
        "The scan is not a medical opinion. It can miss spots or mark something else.",
    ),
    agreement=(
        "I agree that my face photos and scan results are stored and used as described above."
    ),
    agree_label="I agree",
    withdraw_note=(
        "You won't be able to take new scans. The scans you already took stay in My scans until "
        "you delete them."
    ),
)


def in_force(db: Session, user: User) -> ScanConsent | None:
    """The user's agreement to the CURRENT text, or None (none, withdrawn, or an older text)."""
    consent = scan_consent_repository.in_force(db, user.id)
    return consent if consent is not None and consent.version == VERSION else None


def require(db: Session, user: User) -> None:
    """Refuses a scan without an agreement to the current text (checked before the photo is read)."""
    if in_force(db, user) is None:
        raise AppError(
            403,
            "scan_consent_required",
            "Please read and accept how your photos are used before your first scan.",
            details={"version": VERSION},
        )


def agree(db: Session, user: User, version: int) -> ScanConsent:
    """Records the agreement to the text the app showed. Agreeing again changes nothing."""
    if version != VERSION:
        # the app showed an older (or unknown) text: it must show the current one first
        raise AppError(
            409,
            "consent_outdated",
            "This agreement has changed. Please read the new version.",
            details={"version": VERSION},
        )
    current = in_force(db, user)
    if current is not None:
        return current
    # an agreement to an older text is closed, so only one stays in force
    scan_consent_repository.withdraw(db, user.id)
    return scan_consent_repository.add(db, user.id, VERSION)


def withdraw(db: Session, user: User) -> None:
    """Stops new scans. Withdrawing when nothing is in force changes nothing."""
    scan_consent_repository.withdraw(db, user.id)
