"""What the admin website may know about a person: account data only. A field added here is a field
every admin can read, and the privacy notice must say so first."""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, ConfigDict


class UserAccount(BaseModel):
    model_config = ConfigDict(from_attributes=True)

    id: int
    full_name: str
    email: str
    email_verified: bool
    signed_up_with: Literal["email", "google"]
    created_at: datetime
    is_active: bool
    scans: int  # how many, never what they show


class UserAccountPage(BaseModel):
    users: list[UserAccount]
    total: int  # every account that fits the search, not only this page


class UserStatusUpdate(BaseModel):
    model_config = ConfigDict(extra="forbid")

    is_active: bool
