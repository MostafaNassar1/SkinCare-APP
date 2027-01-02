"""The dashboard (page 4), the four reports and the saved reports (page 17) of the admin website."""

from sqlalchemy.orm import Session

from app.core.exceptions import AppError
from app.models import Admin, ReportTemplate
from app.repositories import report_repository, suggestion_repository
from app.repositories.report_repository import NOBODY
from app.schemas.admin_reports import (
    ActivityWeek,
    AppointmentsReport,
    BadgeCount,
    BadgesReport,
    ConcernCount,
    DashboardOut,
    SavedReportCreate,
    SavedReportOut,
    ScanTrendsReport,
    UserActivityReport,
)
from app.services import audit_service, report_service
from app.services.report_service import ZONE, at_least, by_week, hide_small

AREA = "report_templates"
DASHBOARD_WEEKS = 8


def dashboard(db: Session) -> DashboardOut:
    today = report_service.today()
    weeks = report_service.mondays(today, DASHBOARD_WEEKS)
    this_week = report_service.start_of(weeks[-1])
    active = report_repository.activity(db, this_week, ZONE).get(weeks[-1], NOBODY)
    scans = report_repository.scans(db, report_service.start_of(weeks[0]), ZONE)
    return DashboardOut(
        today=today,
        users=report_repository.count_users(db),
        new_users=report_repository.sign_ups(db, this_week, ZONE).get(weeks[-1], NOBODY).rows,
        active_users=hide_small(active.users, active.users),
        scans_per_week=by_week(weeks, scans),
        waiting_for_review=suggestion_repository.count_waiting(db),
    )


def user_activity(db: Session, weeks: int) -> UserActivityReport:
    mondays = report_service.mondays(report_service.today(), weeks)
    since = report_service.start_of(mondays[0])
    new = report_repository.sign_ups(db, since, ZONE)
    active = {w: c.users for w, c in report_repository.activity(db, since, ZONE).items()}
    return UserActivityReport(
        users=report_repository.count_users(db),
        weeks=[
            ActivityWeek(
                week=w,
                new_users=new.get(w, NOBODY).rows,  # exact: the Users page shows every sign-up
                active_users=hide_small(active.get(w, 0), active.get(w, 0)),
            )
            for w in mondays
        ],
    )


def scan_trends(db: Session, weeks: int) -> ScanTrendsReport:
    mondays = report_service.mondays(report_service.today(), weeks)
    since = report_service.start_of(mondays[0])
    people = report_repository.people_who_scanned(db, since)
    concerns = [
        ConcernCount(name=name, at_least=at_least(number, number))
        for name, number in report_repository.people_by_concern(db, since)
    ]
    # sorted by what is shown, never by the real number: the order would give it away
    concerns.sort(key=lambda c: -(c.at_least or 0))
    return ScanTrendsReport(
        scans_per_week=by_week(mondays, report_repository.scans(db, since, ZONE)),
        people_at_least=at_least(people, people),
        concerns=concerns,
    )


def appointments(db: Session, weeks: int) -> AppointmentsReport:
    mondays = report_service.mondays(report_service.today(), weeks)
    since = report_service.start_of(mondays[0])
    status = report_repository.appointments_by_status(db, since)
    return AppointmentsReport(
        added_per_week=by_week(
            mondays, report_repository.appointments_added(db, since, ZONE)
        ),
        # rounded: with the exact weeks, a hidden status could be found by subtraction
        planned_at_least=at_least(*status.get("scheduled", NOBODY)),
        done_at_least=at_least(*status.get("completed", NOBODY)),
        cancelled_at_least=at_least(*status.get("cancelled", NOBODY)),
    )


def badges(db: Session, weeks: int) -> BadgesReport:
    since = report_service.start_of(report_service.mondays(report_service.today(), weeks)[0])
    return BadgesReport(
        badges=[
            BadgeCount(
                title=title,
                is_active=is_active,
                users=hide_small(users, users),
                earned=hide_small(earned, earned),
            )
            for title, is_active, users, earned in report_repository.badges(db, since)
        ]
    )


def _out(saved: ReportTemplate) -> SavedReportOut:
    return SavedReportOut(
        id=saved.id,
        name=saved.name,
        report_type=saved.report_type,
        weeks=saved.filters["weeks"],
    )


def list_saved(db: Session, admin: Admin) -> list[SavedReportOut]:
    return [_out(saved) for saved in report_repository.saved_by(db, admin.id)]


def save(db: Session, admin: Admin, data: SavedReportCreate) -> SavedReportOut:
    """Keeps the choices (report and period), never the numbers: it opens with today's."""
    if report_repository.name_taken(db, admin.id, data.name):
        raise AppError(
            409, "report_name_taken", "You already have a saved report with this name"
        )
    choices = {"weeks": data.weeks}
    saved = ReportTemplate(
        admin_id=admin.id, name=data.name, report_type=data.report_type, filters=choices
    )
    db.add(saved)
    db.flush()
    audit_service.record(
        db, admin, "report.saved",
        area=AREA, target_id=saved.id, label=saved.name,
        after={"report_type": data.report_type, **choices},
    )  # fmt: skip
    db.commit()
    return _out(saved)


def delete_saved(db: Session, admin: Admin, report_id: int) -> None:
    saved = report_repository.get_saved(db, admin.id, report_id)
    if saved is None:
        raise AppError(404, "saved_report_not_found", "Saved report not found")
    audit_service.record(
        db, admin, "report.deleted",
        area=AREA, target_id=saved.id, label=saved.name,
        before={"report_type": saved.report_type, **saved.filters},
    )  # fmt: skip
    db.delete(saved)
    db.commit()
