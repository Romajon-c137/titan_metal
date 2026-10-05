"""Celery-приложение. Задачи автообнаруживаются из apps/*/tasks.py."""
from __future__ import annotations

import os

from celery import Celery

os.environ.setdefault("DJANGO_SETTINGS_MODULE", "config.settings.dev")

app = Celery("custom_messenger")
app.config_from_object("django.conf:settings", namespace="CELERY")
app.autodiscover_tasks()
