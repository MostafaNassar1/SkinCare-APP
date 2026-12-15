from sqlalchemy.orm import Session

from app.models import User
from app.schemas.consent import PrivacyNoticeOut, PrivacySectionOut, ScanConsentOut
from app.services import privacy_notice_service, scan_consent_service


def get_scan_consent(db: Session, user: User) -> ScanConsentOut:
    text = scan_consent_service.TEXT
    consent = scan_consent_service.in_force(db, user)
    return ScanConsentOut(
        version=scan_consent_service.VERSION,
        title=text.title,
        intro=text.intro,
        points=list(text.points),
        agreement=text.agreement,
        agree_label=text.agree_label,
        withdraw_note=text.withdraw_note,
        agreed=consent is not None,
        agreed_at=consent.agreed_at if consent else None,
    )


def agree(db: Session, user: User, version: int) -> ScanConsentOut:
    scan_consent_service.agree(db, user, version)
    db.commit()
    return get_scan_consent(db, user)


def withdraw(db: Session, user: User) -> None:
    scan_consent_service.withdraw(db, user)
    db.commit()


def privacy_notice() -> PrivacyNoticeOut:
    return PrivacyNoticeOut(
        version=privacy_notice_service.VERSION,
        updated_on=privacy_notice_service.UPDATED_ON,
        sections=[
            PrivacySectionOut(id=s.id, title=s.title, points=list(s.points))
            for s in privacy_notice_service.SECTIONS
        ],
    )
