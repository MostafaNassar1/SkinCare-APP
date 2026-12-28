"""Who may use the admin website, checked at login, at refresh and on every request."""

from app.core.exceptions import AppError, account_disabled
from app.models import Admin
from app.models.choices import DASHBOARD_ROLES


def check_dashboard_access(admin: Admin) -> None:
    """Raise 403 unless the admin is active and has a role that may enter."""
    if not admin.is_active:
        raise account_disabled()
    if admin.role not in DASHBOARD_ROLES:
        raise AppError(403, "role_not_allowed", "This account cannot use the admin website")


def check_own_password(admin: Admin) -> None:
    """A password set by a super admin only opens "choose your password"."""
    if admin.must_change_password:
        raise AppError(403, "password_change_required", "Choose your own password first")


def check_super_admin(admin: Admin) -> None:
    if admin.role != "super_admin":
        raise AppError(403, "super_admin_required", "Only a super admin can do this")
