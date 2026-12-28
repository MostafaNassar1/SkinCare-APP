from datetime import datetime
from typing import Annotated, Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator

from app.schemas.auth import FullName, NewEmail, NewPassword, TokenResponse

# stricter than the 8 required for app users: an admin account can change the rules for everyone
ADMIN_PASSWORD_MIN_LENGTH = 12
NewAdminPassword = Annotated[NewPassword, Field(min_length=ADMIN_PASSWORD_MIN_LENGTH)]
DashboardRole = Literal["super_admin", "moderator"]  # = choices.DASHBOARD_ROLES (tested)


class AdminOut(BaseModel):
    """The admin data the dashboard may see (never the password hash)."""

    model_config = ConfigDict(from_attributes=True)

    id: int
    full_name: str
    email: str
    role: str
    clinic_id: int | None  # set only for clinic managers
    is_active: bool
    must_change_password: bool  # true = only "choose your password" works
    created_at: datetime


class AdminAuthResponse(TokenResponse):
    admin: AdminOut


class AdminCreate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    full_name: FullName
    email: NewEmail
    role: DashboardRole
    password: NewAdminPassword  # temporary: they choose their own at the first login


class AdminUpdate(BaseModel):
    """Only the fields sent are changed. No email: it identifies the account."""

    model_config = ConfigDict(extra="forbid")

    full_name: FullName | None = None
    role: DashboardRole | None = None
    is_active: bool | None = None

    @model_validator(mode="after")
    def no_nulls(self) -> "AdminUpdate":
        if any(getattr(self, field) is None for field in self.model_fields_set):
            raise ValueError("A field cannot be null: leave it out to keep it")
        return self


class AdminPasswordSet(BaseModel):
    model_config = ConfigDict(extra="forbid")

    password: NewAdminPassword


class OwnPasswordChange(BaseModel):
    model_config = ConfigDict(extra="forbid")

    current_password: str
    new_password: NewAdminPassword
