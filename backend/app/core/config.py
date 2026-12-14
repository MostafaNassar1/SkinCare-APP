from functools import lru_cache
from pathlib import Path
from typing import Literal

from pydantic import Field, SecretStr, field_validator, model_validator
from pydantic_settings import BaseSettings, SettingsConfigDict
from sqlalchemy.engine import URL

# backend/.env, found relative to this file so it works from any working directory
ENV_FILE = Path(__file__).resolve().parents[2] / ".env"


class Settings(BaseSettings):
    """Application settings, loaded from environment variables or backend/.env."""

    model_config = SettingsConfigDict(env_file=ENV_FILE, env_file_encoding="utf-8")

    app_name: str = "SkinCare API"
    # "production" = the server real users reach (Phase 6: the laptop through the ngrok tunnel).
    # It refuses unsafe settings at start-up (see production_is_safe) and hides /docs.
    environment: Literal["development", "production"] = "development"

    db_host: str = "localhost"
    db_port: int = 5433
    db_name: str = "skincare_app"
    db_user: str = "postgres"
    db_password: str

    # bcrypt cost: each +1 doubles the hashing time. 12 (~0.25 s) makes guessing passwords
    # expensive; tests use 4, because they check that hashing works, not how slow it is.
    bcrypt_rounds: int = Field(default=12, ge=4, le=16)

    # Signs the access tokens. Must stay secret: anyone who has it can create valid tokens.
    jwt_secret: str = Field(min_length=32)
    access_token_expire_minutes: int = 15  # short, so a stolen access token is useless quickly
    refresh_token_expire_days: int = 30  # mobile users stay logged in; rotated on every refresh
    # A phone whose answer was lost (weak signal) may retry the refresh with its old token for this
    # long, as long as the new token was never used. 0 = never (any second use means theft).
    refresh_retry_seconds: int = Field(default=30, ge=0, le=300)
    # admins can change rules and see all appointments, so a stolen session is more dangerous:
    # one working day, then a fresh login
    admin_refresh_token_expire_hours: int = 12

    # At sign-up, reject emails whose domain cannot receive email (DNS lookup). Off in tests,
    # which must not depend on the internet.
    email_check_deliverability: bool = True

    # 6-digit email codes (verification, password reset)
    email_code_expire_minutes: int = 10
    email_code_max_attempts: int = 5  # 6 digits = 1,000,000 options: a script could guess them all
    email_code_resend_seconds: int = 60  # protects inboxes from floods and Gmail's daily limit

    # Outgoing email. "console" prints emails in the server terminal (development, no account
    # needed); "smtp" really sends them through Gmail.
    email_backend: Literal["console", "smtp"] = "console"
    smtp_host: str = "smtp.gmail.com"
    smtp_port: int = 587  # STARTTLS: the connection is encrypted before logging in
    smtp_username: str = ""  # the app's Gmail address, also used as the sender
    smtp_password: SecretStr = SecretStr("")  # Gmail App Password; SecretStr hides it in logs
    email_from_name: str = "SkinCare App"

    # Push notifications: "console" prints them in the server log (tests, development without
    # Firebase); "fcm" sends them through Firebase Cloud Messaging (free, Phase 4 Step 8).
    push_backend: Literal["console", "fcm"] = "console"
    # Key file of the service account that may ONLY send messages (role "Firebase Cloud Messaging
    # API Admin"). Kept outside the repository and OneDrive; the project id is read from it.
    fcm_credentials_file: str = ""

    # Background scheduler (APScheduler inside the backend, decided 2026-10-17): routine and
    # appointment reminders every few minutes, nightly clean-up, weekly map refresh. Off in tests,
    # which call the jobs directly with a chosen "now".
    scheduler_enabled: bool = True
    scheduler_interval_minutes: int = Field(default=5, ge=1, le=60)
    # time zone of the maintenance jobs (03:00 clean-up, Sunday 04:00 map refresh): the app's
    # users are in Lebanon. Reminders always use each user's own time zone.
    scheduler_timezone: str = "Asia/Beirut"
    # Key for POST /internal/scheduler/run (an external trigger such as cron-job.org, if the host
    # puts the server to sleep). Empty = the endpoint does not exist (404).
    scheduler_secret: SecretStr = SecretStr("")

    # Cloudinary (free plan; delivery checked from Lebanon without VPN on 2026-10-29): our own
    # copies of the product pictures (later also the scan photos). Empty = no uploads.
    cloudinary_cloud_name: str = ""
    cloudinary_api_key: str = ""
    cloudinary_api_secret: SecretStr = SecretStr("")

    # Folder with models.json and the ONNX files of the photo scan, made by
    # ml/scripts/build_server_models.py (never committed). Empty = scans answer 503.
    scan_models_dir: str = ""
    scan_threads: int = Field(default=4, ge=1, le=64)  # CPU threads used by one scan

    @field_validator("smtp_password", mode="before")
    @classmethod
    def remove_spaces(cls, value: object) -> object:
        # Google shows App Passwords in groups ("abcd efgh ijkl mnop"); accept them as copied
        return value.replace(" ", "") if isinstance(value, str) else value

    @model_validator(mode="after")
    def smtp_needs_credentials(self) -> "Settings":
        if self.email_backend == "smtp" and not (
            self.smtp_username and self.smtp_password.get_secret_value()
        ):
            raise ValueError("EMAIL_BACKEND=smtp needs SMTP_USERNAME and SMTP_PASSWORD")
        return self

    @model_validator(mode="after")
    def fcm_needs_credentials(self) -> "Settings":
        if self.push_backend == "fcm" and not self.fcm_credentials_file:
            raise ValueError("PUSH_BACKEND=fcm needs FCM_CREDENTIALS_FILE")
        return self

    # Google sign-in: a Google ID token is accepted only if it was issued for one of these OAuth
    # Client IDs (our Web client; later also Android/iOS). Empty = Google sign-in is refused,
    # never "accept any audience".
    google_client_ids: list[str] = []

    # Browser origins allowed to call the API, e.g. ["http://localhost:5173"] for the React admin.
    # Empty = no browser access; the mobile app does not need CORS.
    cors_origins: list[str] = []

    @property
    def is_production(self) -> bool:
        return self.environment == "production"

    @model_validator(mode="after")
    def production_is_safe(self) -> "Settings":
        """A production server must not start with development shortcuts.

        Every problem is listed at once (by setting name, never by value: the error may be logged).
        Development keeps its conveniences (console emails, the postgres login, a short secret).
        """
        if not self.is_production:
            return self
        problems = []
        if len(self.jwt_secret) < 43:  # secrets.token_urlsafe(32) = 43 characters = 256 bits
            problems.append("JWT_SECRET must be at least 43 random characters")
        if self.db_user == "postgres":
            problems.append("DB_USER must be the app's own login, not the postgres admin")
        if len(self.db_password) < 16 or self.db_password in (self.db_user, "postgres"):
            problems.append("DB_PASSWORD must be a strong password (16+ characters)")
        if self.email_backend != "smtp":
            problems.append("EMAIL_BACKEND must be smtp (codes must really be sent)")
        if not self.email_check_deliverability:
            problems.append("EMAIL_CHECK_DELIVERABILITY must be on")
        if self.push_backend != "fcm":
            problems.append("PUSH_BACKEND must be fcm (notifications must really be sent)")
        if self.bcrypt_rounds < 12:
            problems.append("BCRYPT_ROUNDS must be at least 12")
        if not self.scan_models_dir:
            problems.append("SCAN_MODELS_DIR must be set (scans would always fail)")
        if not self.google_client_ids:
            problems.append("GOOGLE_CLIENT_IDS must be set (Google sign-in would always fail)")
        if "*" in self.cors_origins:
            problems.append("CORS_ORIGINS must not contain *")
        if problems:
            raise ValueError("unsafe production settings: " + "; ".join(problems))
        return self

    @property
    def database_url(self) -> URL:
        # URL.create escapes special characters in the password safely
        return URL.create(
            drivername="postgresql+psycopg",
            username=self.db_user,
            password=self.db_password,
            host=self.db_host,
            port=self.db_port,
            database=self.db_name,
        )


@lru_cache
def get_settings() -> Settings:
    """Read the settings once and reuse them for the rest of the app's life."""
    return Settings()
