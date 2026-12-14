"""A production server refuses development shortcuts and does not publish its API description."""

import pytest
from fastapi.testclient import TestClient
from pydantic import ValidationError

from app.core.config import Settings, get_settings
from app.main import create_app

STRONG_SECRET = "x" * 43
STRONG_DB_PASSWORD = "a-long-random-db-password"


def production(**changes) -> Settings:
    """Settings that are safe for production; `changes` makes one of them unsafe."""
    values = dict(
        environment="production",
        jwt_secret=STRONG_SECRET,
        db_user="skincare_app",
        db_password=STRONG_DB_PASSWORD,
        email_backend="smtp",
        smtp_username="sender@example.com",
        smtp_password="app-password",
        email_check_deliverability=True,
        push_backend="fcm",
        fcm_credentials_file="C:/secrets/fcm.json",
        bcrypt_rounds=12,
        scan_models_dir="C:/models",
        google_client_ids=["web-client.apps.googleusercontent.com"],
        cors_origins=[],
    )
    values.update(changes)
    return Settings(_env_file=None, **values)


def refusal(**changes) -> str:
    with pytest.raises(ValidationError) as error:
        production(**changes)
    return str(error.value)


def test_safe_production_settings_are_accepted():
    assert production().is_production


@pytest.mark.parametrize(
    ("changes", "setting"),
    [
        ({"jwt_secret": "y" * 42}, "JWT_SECRET"),
        ({"db_user": "postgres"}, "DB_USER"),
        ({"db_password": "short-password"}, "DB_PASSWORD"),
        ({"db_user": "postgres_app_owner", "db_password": "postgres_app_owner"}, "DB_PASSWORD"),
        ({"email_backend": "console"}, "EMAIL_BACKEND"),
        ({"email_check_deliverability": False}, "EMAIL_CHECK_DELIVERABILITY"),
        ({"push_backend": "console", "fcm_credentials_file": ""}, "PUSH_BACKEND"),
        ({"bcrypt_rounds": 11}, "BCRYPT_ROUNDS"),
        ({"scan_models_dir": ""}, "SCAN_MODELS_DIR"),
        ({"google_client_ids": []}, "GOOGLE_CLIENT_IDS"),
        ({"cors_origins": ["*"]}, "CORS_ORIGINS"),
    ],
)
def test_each_unsafe_setting_is_refused(changes, setting):
    assert setting in refusal(**changes)


def test_every_problem_is_listed_at_once():
    message = refusal(jwt_secret="z" * 32, db_user="postgres", email_backend="console")

    assert "JWT_SECRET" in message and "DB_USER" in message and "EMAIL_BACKEND" in message


def test_the_refusal_never_shows_a_secret_value():
    secret = "my-weak-secret-value-that-is-32ch"
    message = refusal(jwt_secret=secret, db_password="weakpass12")

    assert secret not in message
    assert "weakpass12" not in message


def test_development_keeps_its_shortcuts():
    settings = production(
        environment="development",
        jwt_secret="d" * 32,
        db_user="postgres",
        db_password="postgres",
        email_backend="console",
        push_backend="console",
        bcrypt_rounds=4,
        scan_models_dir="",
    )

    assert not settings.is_production


def test_an_unknown_environment_name_is_refused():
    # a typo such as "prod" must not silently run without the production checks
    assert "environment" in refusal(environment="prod")


def test_tests_never_run_with_production_rules():
    assert get_settings().environment == "development"


DOC_PATHS = ["/docs", "/redoc", "/openapi.json"]


@pytest.mark.parametrize("path", DOC_PATHS)
def test_production_does_not_publish_the_api_description(path):
    # model_copy skips the checks above: only the docs switch is tested here
    settings = get_settings().model_copy(update={"environment": "production"})
    client = TestClient(create_app(settings))

    assert client.get(path).status_code == 404


@pytest.mark.parametrize("path", DOC_PATHS)
def test_development_still_has_the_api_description(path):
    client = TestClient(create_app(get_settings()))

    assert client.get(path).status_code == 200
