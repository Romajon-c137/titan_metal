"""Нормализация телефонов в E.164 (регион по умолчанию KG)."""
from __future__ import annotations

import phonenumbers

from .errors import ValidationFailed

DEFAULT_REGION = "KG"


def normalize_phone(raw: str, region: str = DEFAULT_REGION, field: str = "phone") -> str:
    """
    Возвращает E.164 (например `+996555430820`). Бросает ValidationFailed при мусоре.
    """
    if not raw:
        raise ValidationFailed({field: [{"code": "required", "message": "Не указан"}]})
    try:
        parsed = phonenumbers.parse(raw, region)
    except phonenumbers.NumberParseException as exc:  # noqa: BLE001
        raise ValidationFailed({field: [{"code": "invalid_phone", "message": "Некорректный номер"}]}) from exc
    if not phonenumbers.is_valid_number(parsed):
        raise ValidationFailed({field: [{"code": "invalid_phone", "message": "Некорректный номер"}]})
    return phonenumbers.format_number(parsed, phonenumbers.PhoneNumberFormat.E164)


def to_wa_chat_id(e164: str) -> str:
    """WhatsApp chat id для приватного контакта."""
    digits = e164.lstrip("+")
    return f"{digits}@c.us"
