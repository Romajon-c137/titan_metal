"""
Отправка кодов подтверждения через WhatsApp (Green API).
В dev — консольный backend (пишет код в лог).
"""

from __future__ import annotations

import hmac
import logging
import secrets
from datetime import timedelta
from hashlib import sha256
from typing import Protocol

from django.conf import settings
from django.utils import timezone

log = logging.getLogger(__name__)

OTP_TTL = timedelta(minutes=5)
CODE_LENGTH = 6


def generate_code() -> str:
    return f"{secrets.randbelow(10**CODE_LENGTH):0{CODE_LENGTH}d}"


def hash_code(challenge_id: str, code: str) -> str:
    key = settings.OTP_HMAC_KEY.encode("utf-8")
    msg = f"{challenge_id}:{code}".encode("utf-8")
    return hmac.new(key, msg, sha256).hexdigest()


def verify_code(challenge_id: str, code: str, expected_hash: str) -> bool:
    return hmac.compare_digest(hash_code(challenge_id, code), expected_hash)


class OtpDeliveryBackend(Protocol):
    def send(self, phone: str, code: str, purpose: str) -> str:
        """Возвращает delivery_status: sent | queued | failed."""


class ConsoleBackend:
    def send(self, phone: str, code: str, purpose: str) -> str:
        log.warning("OTP for %s (%s): %s", phone, purpose, code)
        return "sent"


class GreenApiBackend:
    def send(self, phone: str, code: str, purpose: str) -> str:
        # Реальная отправка — Celery-задача apps.whatsapp.tasks.send_otp.
        # Здесь только ставим задачу; сам код хранится в аргументе задачи.
        from apps.whatsapp.tasks import send_otp

        send_otp.delay(phone=phone, code=code, purpose=purpose)
        return "queued"


def get_backend() -> OtpDeliveryBackend:
    name = getattr(settings, "OTP_DELIVERY_BACKEND", "console")
    if name == "green_api":
        return GreenApiBackend()
    return ConsoleBackend()
