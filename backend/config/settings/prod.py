from .base import *  # noqa: F401,F403
from .base import env

DEBUG = False
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
SECURE_SSL_REDIRECT = True
SESSION_COOKIE_SECURE = True
CSRF_COOKIE_SECURE = True
SECURE_HSTS_SECONDS = 31536000
SECURE_HSTS_INCLUDE_SUBDOMAINS = True
SECURE_HSTS_PRELOAD = True

# Обязательные секреты — без default, чтобы упасть на старте.
_REQUIRED = ["SECRET_KEY", "JWT_SIGNING_KEY", "OTP_HMAC_KEY", "DATABASE_URL", "REDIS_URL",
             "ALLOWED_HOSTS", "CSRF_TRUSTED_ORIGINS"]
for _var in _REQUIRED:
    if not env(_var, default=""):
        raise RuntimeError(f"Missing required env var for prod: {_var}")

if env("OTP_DELIVERY_BACKEND") == "console":
    raise RuntimeError("console OTP backend is not allowed in production")
