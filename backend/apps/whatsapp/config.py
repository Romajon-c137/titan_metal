"""Конфиг Green API инстансов: секреты только из env."""
from __future__ import annotations

import os
from dataclasses import dataclass


@dataclass
class InstanceCredentials:
    id_instance: str
    api_url: str
    media_url: str
    token: str
    webhook_token: str
    webhook_slug: str


def get_credentials(id_instance: str) -> InstanceCredentials | None:
    """Читает переменные окружения GREEN_API_INSTANCE_<id>_*."""
    prefix = f"GREEN_API_INSTANCE_{id_instance}"
    token = os.getenv(f"{prefix}_TOKEN")
    if not token:
        return None
    return InstanceCredentials(
        id_instance=id_instance,
        api_url=os.getenv(f"{prefix}_URL", ""),
        media_url=os.getenv(f"{prefix}_MEDIA_URL", ""),
        token=token,
        webhook_token=os.getenv(f"{prefix}_WEBHOOK_TOKEN", ""),
        webhook_slug=os.getenv(f"{prefix}_WEBHOOK_SLUG", ""),
    )
