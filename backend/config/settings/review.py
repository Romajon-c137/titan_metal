"""Isolated review tests. DATABASE_URL must point to a disposable PostgreSQL database."""
from .test import *  # noqa: F401,F403

CACHES = {"default": {"BACKEND": "django.core.cache.backends.locmem.LocMemCache"}}
CELERY_BROKER_URL = "memory://"
