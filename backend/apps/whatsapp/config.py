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


@dataclass
class WazzupCredentials:
    api_url: str
    token: str
    channel_id: str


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


def get_wazzup_credentials(channel_id: str) -> WazzupCredentials | None:
    token = os.getenv("WAZZUP_API_KEY")
    if not token or not channel_id:
        return None
    return WazzupCredentials(
        api_url=os.getenv("WAZZUP_API_URL", "https://api.wazzup24.com/v3"),
        token=token,
        channel_id=channel_id,
    )
