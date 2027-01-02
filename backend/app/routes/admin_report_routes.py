"""The admin website's numbers: totals only (services/report_service.py says what is hidden).
Super admins and moderators."""

from fastapi import APIRouter, Depends, status

from app.controllers import admin_reports_controller
from app.core.dependencies import CurrentAdmin
from app.routes.admin_routes import DB, private_answer
from app.schemas.admin_reports import (
    AppointmentsReport,
    BadgesReport,
    DashboardOut,
    SavedReportCreate,
    SavedReportOut,
    ScanTrendsReport,
    UserActivityReport,
    WeeksQuery,
)

router = APIRouter(prefix="/admin", tags=["Admin reports"], dependencies=[Depends(private_answer)])


@router.get("/dashboard", response_model=DashboardOut)
def dashboard(admin: CurrentAdmin, db: DB):
    """This week so far, and the scans of the last 8 weeks."""
    return admin_reports_controller.dashboard(db)


@router.get("/reports/user-activity", response_model=UserActivityReport)
def user_activity(admin: CurrentAdmin, db: DB, weeks: WeeksQuery = 8):
    """New and active users per week. Active = ticked a routine step or scanned."""
    return admin_reports_controller.user_activity(db, weeks)


@router.get("/reports/scan-trends", response_model=ScanTrendsReport)
def scan_trends(admin: CurrentAdmin, db: DB, weeks: WeeksQuery = 8):
    """Scans per week, and people by concern in their latest scan (steps of 5, never exact)."""
    return admin_reports_controller.scan_trends(db, weeks)


@router.get("/reports/appointments", response_model=AppointmentsReport)
def appointments(admin: CurrentAdmin, db: DB, weeks: WeeksQuery = 8):
    """Appointments added per week, and where they stand now."""
    return admin_reports_controller.appointments(db, weeks)


@router.get("/reports/badges", response_model=BadgesReport)
def badges(admin: CurrentAdmin, db: DB, weeks: WeeksQuery = 8):
    """How many users have each badge, and how many earned it in the period."""
    return admin_reports_controller.badges(db, weeks)


@router.get("/saved-reports", response_model=list[SavedReportOut])
def saved_reports(admin: CurrentAdmin, db: DB):
    """The admin's own."""
    return admin_reports_controller.list_saved(db, admin)


@router.post(
    "/saved-reports", response_model=SavedReportOut, status_code=status.HTTP_201_CREATED
)
def save_report(data: SavedReportCreate, admin: CurrentAdmin, db: DB):
    """Keeps the report and the period under a name, never the numbers. 409
    `report_name_taken`."""
    return admin_reports_controller.save(db, admin, data)


@router.delete("/saved-reports/{report_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_saved_report(report_id: int, admin: CurrentAdmin, db: DB) -> None:
    """Your own only. 404 `saved_report_not_found`."""
    admin_reports_controller.delete_saved(db, admin, report_id)
