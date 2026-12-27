# Importing every model here registers all 37 tables on Base.metadata,
# which Alembic needs to compare the models with the database.
from app.models.achievement import Achievement, UserAchievement
from app.models.admin import Admin, AdminLoginAttempt
from app.models.appointment import Appointment, CalendarEvent
from app.models.audit import AuditLog, ReportTemplate
from app.models.auth_token import EmailToken, RefreshToken
from app.models.clinic import Clinic, Doctor
from app.models.consent import ScanConsent
from app.models.ingredient import Ingredient, IngredientConflict, UserAllergy
from app.models.notification import Notification, UserDevice
from app.models.product import (
    Product,
    ProductIngredient,
    ProductSuggestion,
    RoutineStepIngredient,
    RoutineStepProduct,
    RuleProduct,
)
from app.models.referral import Referral
from app.models.routine import (
    ConcernRecommendationMapping,
    Routine,
    RoutineLog,
    RoutineStep,
    RoutineStepPause,
)
from app.models.scan import ScanPhotoDeletion, ScanResult, ScanResultConcern, SkinConcern
from app.models.user import User, UserProfile
from app.models.weather import WeatherSkinTip

__all__ = [
    "Achievement",
    "Admin",
    "AdminLoginAttempt",
    "Appointment",
    "AuditLog",
    "CalendarEvent",
    "Clinic",
    "ConcernRecommendationMapping",
    "Doctor",
    "EmailToken",
    "Ingredient",
    "IngredientConflict",
    "Notification",
    "Product",
    "ProductIngredient",
    "ProductSuggestion",
    "Referral",
    "RefreshToken",
    "ReportTemplate",
    "Routine",
    "RoutineLog",
    "RoutineStep",
    "RoutineStepIngredient",
    "RoutineStepPause",
    "RoutineStepProduct",
    "RuleProduct",
    "ScanConsent",
    "ScanPhotoDeletion",
    "ScanResult",
    "ScanResultConcern",
    "SkinConcern",
    "User",
    "UserAchievement",
    "UserAllergy",
    "UserDevice",
    "UserProfile",
    "WeatherSkinTip",
]
