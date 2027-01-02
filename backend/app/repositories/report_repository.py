"""Counts for the dashboard and the reports. These are the REAL numbers: they only leave the server
through services/report_service.py, which hides small groups."""

from datetime import date, datetime
from typing import NamedTuple

from sqlalchemy import ColumnElement, Row, Select, func, literal_column, select, union_all
from sqlalchemy.dialects.postgresql import distinct_on
from sqlalchemy.orm import Session

from app.models import (
    Achievement,
    Appointment,
    ReportTemplate,
    RoutineLog,
    ScanResult,
    ScanResultConcern,
    SkinConcern,
    User,
    UserAchievement,
)


class Count(NamedTuple):
    rows: int
    users: int  # how many different people are behind the rows


NOBODY = Count(0, 0)


def _monday(moment: ColumnElement, zone: str) -> ColumnElement:
    # written into the SQL (our own constant, never input): PostgreSQL must see the same
    # expression in SELECT and GROUP BY
    return func.date_trunc(
        literal_column("'week'"), func.timezone(literal_column(f"'{zone}'"), moment)
    )


def _per_week(
    db: Session, user_id: ColumnElement, moment: ColumnElement, since: datetime, zone: str
) -> dict[date, Count]:
    week = _monday(moment, zone)
    rows = db.execute(
        select(week, func.count(), func.count(user_id.distinct()))
        .where(moment >= since)
        .group_by(week)
    )
    return {monday.date(): Count(number, users) for monday, number, users in rows}


def count_users(db: Session) -> int:
    return db.scalar(select(func.count()).select_from(User))


def sign_ups(db: Session, since: datetime, zone: str) -> dict[date, Count]:
    return _per_week(db, User.id, User.created_at, since, zone)


def scans(db: Session, since: datetime, zone: str) -> dict[date, Count]:
    return _per_week(db, ScanResult.user_id, ScanResult.scanned_at, since, zone)


def appointments_added(db: Session, since: datetime, zone: str) -> dict[date, Count]:
    return _per_week(db, Appointment.user_id, Appointment.created_at, since, zone)


def activity(db: Session, since: datetime, zone: str) -> dict[date, Count]:
    """Ticked routine steps and scans together: a person who did both is one person."""
    done = union_all(
        select(RoutineLog.user_id, RoutineLog.completed_at.label("at")),
        select(ScanResult.user_id, ScanResult.scanned_at),
    ).subquery()
    return _per_week(db, done.c.user_id, done.c.at, since, zone)


def _latest_scans(since: datetime) -> Select:
    """One scan per person: their latest one. An older scan never counts."""
    return (
        select(ScanResult.id)
        .where(ScanResult.scanned_at >= since)
        .ext(distinct_on(ScanResult.user_id))
        .order_by(ScanResult.user_id, ScanResult.scanned_at.desc(), ScanResult.id.desc())
    )


def people_who_scanned(db: Session, since: datetime) -> int:
    return db.scalar(select(func.count()).select_from(_latest_scans(since).subquery()))


def people_by_concern(db: Session, since: datetime) -> list[Row[tuple[str, int]]]:
    """(name, people) for every concern the photo can show, also those nobody has."""
    latest = _latest_scans(since).subquery()
    found = (
        select(ScanResultConcern.skin_concern_id, func.count().label("people"))
        .where(ScanResultConcern.scan_result_id.in_(select(latest.c.id)))
        .group_by(ScanResultConcern.skin_concern_id)
        .subquery()
    )
    return list(
        db.execute(
            select(SkinConcern.display_name, func.coalesce(found.c.people, 0))
            .outerjoin(found, found.c.skin_concern_id == SkinConcern.id)
            .where(SkinConcern.detection_method == "photo")
            .order_by(SkinConcern.display_name)
        )
    )


def appointments_by_status(db: Session, since: datetime) -> dict[str, Count]:
    """The appointments added since then, by their status today."""
    rows = db.execute(
        select(Appointment.status, func.count(), func.count(Appointment.user_id.distinct()))
        .where(Appointment.created_at >= since)
        .group_by(Appointment.status)
    )
    return {status: Count(number, users) for status, number, users in rows}


def badges(db: Session, since: datetime) -> list[Row[tuple[str, bool, int, int]]]:
    """(title, is_active, people who have it, people who earned it since then)."""
    return list(
        db.execute(
            select(
                Achievement.title,
                Achievement.is_active,
                func.count(UserAchievement.id),
                func.count(UserAchievement.id).filter(UserAchievement.earned_at >= since),
            )
            .outerjoin(UserAchievement, UserAchievement.achievement_id == Achievement.id)
            .group_by(Achievement.id)
            .order_by(Achievement.is_active.desc(), Achievement.title)
        )
    )


def saved_by(db: Session, admin_id: int) -> list[ReportTemplate]:
    return list(
        db.scalars(
            select(ReportTemplate)
            .where(ReportTemplate.admin_id == admin_id)
            .order_by(func.lower(ReportTemplate.name), ReportTemplate.id)
        )
    )


def get_saved(db: Session, admin_id: int, report_id: int) -> ReportTemplate | None:
    """Only the admin's own: somebody else's is the same as one that does not exist."""
    return db.scalar(
        select(ReportTemplate).where(
            ReportTemplate.id == report_id, ReportTemplate.admin_id == admin_id
        )
    )


def name_taken(db: Session, admin_id: int, name: str) -> bool:
    return (
        db.scalar(
            select(ReportTemplate.id)
            .where(
                ReportTemplate.admin_id == admin_id,
                func.lower(ReportTemplate.name) == func.lower(name),
            )
            .limit(1)
        )
        is not None
    )
