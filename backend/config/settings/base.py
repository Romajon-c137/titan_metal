"""
Базовые настройки Django. Наследуются dev/test/prod.

Правила:
- Все значения из ENV через django-environ (см. .env.example).
- ATOMIC_REQUESTS = False; транзакции — явные в сервисах (01-system §1.4).
- USE_TZ = True, TIME_ZONE = UTC; вход/выход — ISO 8601 с Z.
"""

from __future__ import annotations

from datetime import timedelta
from pathlib import Path

import environ

BASE_DIR = Path(__file__).resolve().parent.parent.parent  # backend/
PROJECT_ROOT = BASE_DIR.parent  # репозиторий

env = environ.Env(
    DEBUG=(bool, False),
    ALLOWED_HOSTS=(list, ["*"]),
    CSRF_TRUSTED_ORIGINS=(list, []),
    ORDER_NUMBER_START=(int, 1000),
    LOG_LEVEL=(str, "INFO"),
    OTP_DELIVERY_BACKEND=(str, "console"),
)
# Файл .env читается только dev.py; prod ждёт всё из окружения.

# --------------------- security ---------------------
SECRET_KEY = env("SECRET_KEY", default="django-insecure-change-me")
DEBUG = env.bool("DEBUG")
ALLOWED_HOSTS = env.list("ALLOWED_HOSTS")
CSRF_TRUSTED_ORIGINS = env.list("CSRF_TRUSTED_ORIGINS")

# --------------------- apps -------------------------
INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "django.contrib.postgres",
    # third party
    "rest_framework",
    "rest_framework_simplejwt.token_blacklist",
    "drf_spectacular",
    "channels",
    # domain apps
    "apps.core",
    "apps.accounts",
    "apps.districts",
    "apps.contacts",
    "apps.orders",
    "apps.realtime",
    "apps.whatsapp",
    "apps.conversations",
    "apps.calls",
]

MIDDLEWARE = [
    "apps.core.middleware.RequestIdMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "config.urls"
TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.debug",
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
            ],
        },
    },
]

WSGI_APPLICATION = "config.wsgi.application"
ASGI_APPLICATION = "config.asgi.application"

# --------------------- database ---------------------
DATABASES = {
    "default": env.db(
        "DATABASE_URL",
        default="postgres://crm:crm@localhost:5432/crm",
    ),
}
# ASGI requests must not retain thread-local database connections.
DATABASES["default"]["CONN_MAX_AGE"] = 0
DATABASES["default"]["CONN_HEALTH_CHECKS"] = True
DATABASES["default"]["ATOMIC_REQUESTS"] = False

# --------------------- auth -------------------------
AUTH_USER_MODEL = "accounts.User"
AUTHENTICATION_BACKENDS = ["django.contrib.auth.backends.ModelBackend"]

PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.Argon2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2SHA1PasswordHasher",
    "django.contrib.auth.hashers.BCryptSHA256PasswordHasher",
    "django.contrib.auth.hashers.ScryptPasswordHasher",
]

AUTH_PASSWORD_VALIDATORS = [
    {
        "NAME": "django.contrib.auth.password_validation.MinimumLengthValidator",
        "OPTIONS": {"min_length": 8},
    },
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

# --------------------- i18n -------------------------
LANGUAGE_CODE = "ru"
TIME_ZONE = "UTC"
USE_I18N = True
USE_TZ = True
PBX_TIME_ZONE = env("PBX_TIME_ZONE", default="Asia/Bishkek")

# --------------------- static -----------------------
STATIC_URL = "static/"
STATIC_ROOT = BASE_DIR / "staticfiles"
MEDIA_URL = "/media/"
MEDIA_ROOT = BASE_DIR / "media"
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# --------------------- DRF --------------------------
REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": ("apps.accounts.authentication.VersionedJWTAuthentication",),
    "DEFAULT_PERMISSION_CLASSES": (
        "rest_framework.permissions.IsAuthenticated",
        "apps.accounts.permissions.HasOrganization",
    ),
    "DEFAULT_RENDERER_CLASSES": ("rest_framework.renderers.JSONRenderer",),
    "DEFAULT_PARSER_CLASSES": ("rest_framework.parsers.JSONParser",),
    "DEFAULT_PAGINATION_CLASS": "apps.core.pagination.CursorPage",
    "PAGE_SIZE": 20,
    "DEFAULT_SCHEMA_CLASS": "drf_spectacular.openapi.AutoSchema",
    "EXCEPTION_HANDLER": "apps.core.errors.problem_exception_handler",
    "TEST_REQUEST_DEFAULT_FORMAT": "json",
}

SPECTACULAR_SETTINGS = {
    "TITLE": "Custom Messenger CRM API",
    "VERSION": "1.0.0-draft.4",
    "SERVE_INCLUDE_SCHEMA": False,
    "COMPONENT_SPLIT_REQUEST": True,
    "COMPONENT_SPLIT_PATCH": True,
    "SCHEMA_PATH_PREFIX": r"/api/v1",
}

# --------------------- simplejwt --------------------
SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=15),
    "REFRESH_TOKEN_LIFETIME": timedelta(days=30),
    "ROTATE_REFRESH_TOKENS": True,
    "BLACKLIST_AFTER_ROTATION": True,
    "UPDATE_LAST_LOGIN": False,
    "ALGORITHM": "HS256",
    "SIGNING_KEY": env("JWT_SIGNING_KEY", default=SECRET_KEY),
    "AUTH_HEADER_TYPES": ("Bearer",),
    "USER_ID_FIELD": "id",
    "USER_ID_CLAIM": "user_id",
    "AUTH_TOKEN_CLASSES": ("rest_framework_simplejwt.tokens.AccessToken",),
}

# --------------------- caches / channels ------------
CACHES = {
    "default": env.cache_url("REDIS_URL", default="rediscache://localhost:6379/0"),
}

CHANNEL_LAYERS = {
    "default": {
        # Pub/Sub keeps long-lived WebSockets open without the five-second
        # blocking-pop timeout used by the core layer in this dependency set.
        "BACKEND": "channels_redis.pubsub.RedisPubSubChannelLayer",
        "CONFIG": {"hosts": [env("CHANNEL_LAYER_URL", default="redis://localhost:6379/2")]},
    }
}

# --------------------- celery -----------------------
CELERY_BROKER_URL = env("CELERY_BROKER_URL", default="redis://localhost:6379/1")
CELERY_RESULT_BACKEND = None
CELERY_TASK_SERIALIZER = "json"
CELERY_RESULT_SERIALIZER = "json"
CELERY_ACCEPT_CONTENT = ["json"]
CELERY_TASK_ACKS_LATE = True
CELERY_TASK_REJECT_ON_WORKER_LOST = True
CELERY_WORKER_PREFETCH_MULTIPLIER = 1
CELERY_TASK_TIME_LIMIT = 300
CELERY_TASK_SOFT_TIME_LIMIT = 240
CELERY_BEAT_SCHEDULE: dict = {
    "whatsapp-connection-state": {"task": "whatsapp.refresh_states", "schedule": 30.0},
    "whatsapp-inbound-recovery": {"task": "whatsapp.recover_inbound", "schedule": 60.0},
    "whatsapp-outbound-recovery": {"task": "whatsapp.recover_outbound", "schedule": 60.0},
}

# --------------------- storages / S3 ----------------
STORAGES = {
    "default": {"BACKEND": "django.core.files.storage.FileSystemStorage"},
    "staticfiles": {"BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"},
}
S3_ENDPOINT_URL = env("S3_ENDPOINT_URL", default="")
S3_BUCKET = env("S3_BUCKET", default="")
S3_ACCESS_KEY = env("S3_ACCESS_KEY", default="")
S3_SECRET_KEY = env("S3_SECRET_KEY", default="")
S3_REGION = env("S3_REGION", default="us-east-1")

# --------------------- app-specific -----------------
ORDER_NUMBER_START = env.int("ORDER_NUMBER_START")
OTP_DELIVERY_BACKEND = env("OTP_DELIVERY_BACKEND")
DEMO_TRUST_ALL_DEVICES = env.bool("DEMO_TRUST_ALL_DEVICES", default=False)
OTP_HMAC_KEY = env("OTP_HMAC_KEY", default=SECRET_KEY)
GREEN_API_OTP_INSTANCE = env("GREEN_API_OTP_INSTANCE", default="")
PUBLIC_BASE_URL = env("PUBLIC_BASE_URL", default="http://localhost:8000")
WHATSAPP_ASSIGNMENT_MESSAGE_TEMPLATE = env(
    "WHATSAPP_ASSIGNMENT_MESSAGE_TEMPLATE",
    default=(
        "Саламатсызбы! Сиздин №{order_number} буйрутмаңызды {employee_name} аттуу "
        "кызматкерибиз кабыл алды. Мындан ары ал сиздин буйрутмаңызга жооптуу мастер болот.\n\n"
        "Кандайдыр бир суроолоруңуз болсо, 0998666555 номерине түз чалып байланышсаңыз "
        "болот (WhatsApp аркылуу эмес)."
    ),
)
DJANGO_ADMIN_PATH = env("DJANGO_ADMIN_PATH", default="admin/")
PBX_STAFF_URL = env("PBX_STAFF_URL", default="")
PBX_STAFF_TOKEN = env("PBX_STAFF_TOKEN", default="")
PBX_STAFF_ORGANIZATION = env("PBX_STAFF_ORGANIZATION", default="")
PBX_IMPORT_TOKEN = env("PBX_IMPORT_TOKEN", default="")
PBX_RECORDINGS_ROOT = env("PBX_RECORDINGS_ROOT", default="/pbx-recordings")
PBX_OUTGOING_SPOOL = env("PBX_OUTGOING_SPOOL", default="/pbx-outgoing")
PBX_TMP_SPOOL = env("PBX_TMP_SPOOL", default="/pbx-tmp")

# --------------------- logging ----------------------
LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "formatters": {
        "json": {"()": "apps.core.logging_setup.JsonFormatter"},
        "console": {"format": "%(levelname)s %(asctime)s %(name)s %(message)s"},
    },
    "filters": {
        "request_id": {"()": "apps.core.logging_setup.RequestIdFilter"},
    },
    "handlers": {
        "console": {
            "class": "logging.StreamHandler",
            "formatter": "json" if not DEBUG else "console",
            "filters": ["request_id"],
        },
    },
    "root": {"handlers": ["console"], "level": env("LOG_LEVEL")},
}

OPENAI_API_KEY = env("OPENAI_API_KEY", default="")
GROQ_API_KEY = env("GROQ_API_KEY", default="")

ASSISTANT_VOICE_TOKEN = env("ASSISTANT_VOICE_TOKEN", default="")
ASSISTANT_VOICE_ELEVEN_KEY = env("ASSISTANT_VOICE_ELEVEN_KEY", default="")
ASSISTANT_VOICE_AGENT_ID = env("ASSISTANT_VOICE_AGENT_ID", default="")
ASSISTANT_VOICE_PHONE_ID = env("ASSISTANT_VOICE_PHONE_ID", default="")
ASSISTANT_VOICE_EXTENSION = env("ASSISTANT_VOICE_EXTENSION", default="")
ASSISTANT_VOICE_ORGANIZATION = env.int("ASSISTANT_VOICE_ORGANIZATION", default=0)
