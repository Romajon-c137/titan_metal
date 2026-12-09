"""Сервисы accounts: организация, вход, коды подтверждения, установка пароля."""

from __future__ import annotations

import secrets
from datetime import timedelta
from typing import Any

from django.contrib.auth.hashers import make_password
from django.contrib.auth.password_validation import validate_password
from django.core.cache import cache
from django.core.exceptions import ValidationError as DjangoValidationError
from django.db import transaction
from django.utils import timezone

from apps.core.counters import OrganizationCounter, next_value
from apps.core.errors import Conflict, Forbidden, Gone, Unauthenticated, ValidationFailed
from apps.core.phones import normalize_phone

from .enums import OtpPurpose, Role
from .models import Device, Organization, OtpChallenge, User
from .otp import OTP_TTL, generate_code, get_backend, hash_code, verify_code
from .tokens import issue_tokens

PWD_SETUP_TTL = timedelta(minutes=10)


# ------------------------- organization ----------------------------


def create_organization(name: str, slug: str, timezone_name: str = "Asia/Bishkek") -> Organization:
    with transaction.atomic():
        org = Organization.objects.create(name=name, slug=slug, timezone=timezone_name)
        # Инициализируем счётчики (номер заказа стартует с ORDER_NUMBER_START).
        for key in (OrganizationCounter.ORDER_NUMBER, OrganizationCounter.EVENT_SEQ):
            OrganizationCounter.objects.get_or_create(
                organization=org, key=key, defaults={"value": _initial(key)}
            )
        return org


def _initial(key: str) -> int:
    from django.conf import settings

    if key == OrganizationCounter.ORDER_NUMBER:
        return int(settings.ORDER_NUMBER_START) - 1
    return 0


# ------------------------- login/refresh/logout --------------------


def login(*, phone: str, password: str, device: dict[str, Any]) -> dict[str, Any]:
    """
    Возвращает либо `{ tokens: ... }` (устройство доверенное) либо `{ challenge: ... }` (нужен OTP).
    """
    e164 = normalize_phone(phone)
    user = User.objects.filter(phone=e164).first()
    if user is None:
        # выравниваем время: считаем пустой пароль
        make_password("dummy")
        raise Unauthenticated(code="invalid_credentials", title="Неверный номер или пароль")
    if not user.has_usable_password():
        raise Unauthenticated(code="account_not_activated", title="Аккаунт ещё не активирован")
    if not user.check_password(password) or not user.is_active:
        raise Unauthenticated(code="invalid_credentials", title="Неверный номер или пароль")

    device_row = _upsert_device(user, device)
    from django.conf import settings

    trust_all = bool(getattr(settings, "DEMO_TRUST_ALL_DEVICES", False))
    if device_row.is_trusted or trust_all:
        if trust_all and not device_row.is_trusted:
            device_row.verified_at = timezone.now()
            device_row.save(update_fields=["verified_at"])
            _mark_phone_verified(user)
        return {"tokens": issue_tokens(user, device_row.device_id)}
    challenge = request_otp(phone=e164, purpose=OtpPurpose.LOGIN, device=device)
    return {"challenge": challenge}


def logout(*, refresh_token: str) -> None:
    from rest_framework_simplejwt.tokens import RefreshToken

    token = RefreshToken(refresh_token)
    token.blacklist()
    if token.get("device_id"):
        Device.objects.filter(user_id=token["user_id"], device_id=token["device_id"]).update(
            push_token=""
        )


# ------------------------- OTP -------------------------------------


@transaction.atomic
def request_otp(*, phone: str, purpose: str, device: dict[str, Any]) -> dict[str, Any]:
    e164 = normalize_phone(phone)
    user = User.objects.select_for_update().filter(phone=e164).first()

    # Не раскрываем существование номера: неизвестный или неподходящая цель — фейк challenge.
    if user is None or not _purpose_applicable(user, purpose):
        return _fake_challenge()

    _enforce_otp_rate_limits(phone=e164)

    _upsert_device(user, device)
    code = generate_code()
    ch = OtpChallenge.objects.create(
        user=user,
        phone=e164,
        purpose=purpose,
        device_id=device["device_id"],
        code_hash="placeholder",
        expires_at=timezone.now() + OTP_TTL,
    )
    ch.code_hash = hash_code(str(ch.id), code)
    ch.delivery_status = get_backend().send(phone=e164, code=code, purpose=purpose)
    ch.save(update_fields=["code_hash", "delivery_status"])

    return {
        "challenge_id": str(ch.id),
        "channel": "whatsapp",
        "expires_at": ch.expires_at.isoformat(),
        "resend_available_at": (ch.created_at + timedelta(seconds=60)).isoformat(),
    }


def verify_otp(*, challenge_id: str, code: str) -> dict[str, Any]:
    failure = None
    with transaction.atomic():
        ch = (
            OtpChallenge.objects.select_for_update()
            .filter(pk=challenge_id, consumed_at__isnull=True)
            .first()
        )
        if ch is None or ch.expires_at < timezone.now():
            raise Gone(code="otp_expired", title="Код просрочен")
        if not verify_code(str(ch.id), code, ch.code_hash):
            ch.attempts += 1
            if ch.attempts >= 5:
                ch.consumed_at = timezone.now()
                failure = Gone(code="otp_expired", title="Слишком много попыток")
            else:
                failure = ValidationFailed(
                    {"code": [{"code": "invalid_code", "message": "Неверный код"}]}
                )
            ch.save(update_fields=["attempts", "consumed_at"])
        else:
            return _complete_otp(ch)
    raise failure


def _complete_otp(ch: OtpChallenge) -> dict[str, Any]:
    ch.consumed_at = timezone.now()
    ch.save(update_fields=["consumed_at"])
    user = User.objects.get(pk=ch.user_id)

    if ch.purpose == OtpPurpose.LOGIN:
        device_row = Device.objects.get(user=user, device_id=ch.device_id)
        device_row.verified_at = timezone.now()
        device_row.revoked_at = None
        device_row.save(update_fields=["verified_at", "revoked_at"])
        _mark_phone_verified(user)
        return {"tokens": issue_tokens(user, ch.device_id), "password_setup_token": None}

    token = secrets.token_urlsafe(32)
    cache.set(
        _pst_key(token),
        {"user_id": user.id, "device_id": str(ch.device_id), "token_version": user.token_version},
        int(PWD_SETUP_TTL.total_seconds()),
    )
    return {"tokens": None, "password_setup_token": token}


def set_password_from_token(*, token: str, password: str) -> dict[str, Any]:
    info = cache.get(_pst_key(token))
    if info is None:
        raise Gone(code="otp_expired", title="Токен просрочен")
    user = User.objects.get(pk=info["user_id"])
    try:
        validate_password(password, user=user)
    except DjangoValidationError as exc:
        raise ValidationFailed(
            {
                "password": [
                    {"code": e.code or "invalid", "message": " ".join(e.messages)}
                    for e in exc.error_list
                ]
            }
        ) from exc
    with transaction.atomic():
        user = User.objects.select_for_update().get(pk=user.pk)
        # Recheck after locking: only one concurrent request may consume the token.
        if (cache.get(_pst_key(token)) != info
                or user.token_version != info.get("token_version", user.token_version)):
            raise Gone(code="otp_expired", title="Токен просрочен")
        if not user.is_active:
            raise Unauthenticated(code="invalid_credentials", title="Аккаунт отключён")
        user.set_password(password)
        user.token_version += 1
        user.save(update_fields=["password", "token_version"])
        _mark_phone_verified(user)
        Device.objects.filter(user=user).update(verified_at=None)
        device_row, _ = Device.objects.get_or_create(
            user=user, device_id=info["device_id"], defaults={"platform": "android"}
        )
        device_row.verified_at = timezone.now()
        device_row.revoked_at = None
        device_row.save(update_fields=["verified_at", "revoked_at"])
        tokens = issue_tokens(user, info["device_id"])
        transaction.on_commit(lambda: cache.delete(_pst_key(token)))
    return {"tokens": tokens}


# ------------------------- helpers ---------------------------------


def _purpose_applicable(user: User, purpose: str) -> bool:
    if not user.is_active:
        return False
    if purpose == OtpPurpose.ACTIVATE:
        return not user.has_usable_password()
    if purpose == OtpPurpose.RESET_PASSWORD:
        return user.has_usable_password()
    if purpose == OtpPurpose.LOGIN:
        return user.has_usable_password() and user.is_active
    return False


def _fake_challenge() -> dict[str, Any]:
    import uuid

    now = timezone.now()
    return {
        "challenge_id": str(uuid.uuid4()),
        "channel": "whatsapp",
        "expires_at": (now + OTP_TTL).isoformat(),
        "resend_available_at": (now + timedelta(seconds=60)).isoformat(),
    }


def _enforce_otp_rate_limits(*, phone: str) -> None:
    """1 в минуту и 5 в час на номер (05-auth §5.2)."""
    now = timezone.now()
    recent = OtpChallenge.objects.filter(phone=phone, created_at__gt=now - timedelta(hours=1))
    if recent.filter(created_at__gt=now - timedelta(seconds=60)).exists():
        raise Conflict(code="rate_limited", title="Слишком часто", meta={"retry_after": 60})
    if recent.count() >= 5:
        raise Conflict(
            code="rate_limited", title="Слишком много запросов", meta={"retry_after": 3600}
        )


def _upsert_device(user: User, device: dict[str, Any]) -> Device:
    row, _created = Device.objects.get_or_create(
        user=user,
        device_id=device["device_id"],
        defaults={"platform": device["platform"], "app_version": device.get("app_version", "")},
    )
    row.platform = device["platform"]
    row.app_version = device.get("app_version", "")
    row.last_seen_at = timezone.now()
    row.save(update_fields=["platform", "app_version", "last_seen_at"])
    return row


def _mark_phone_verified(user: User) -> None:
    if user.phone_verified_at is None:
        user.phone_verified_at = timezone.now()
        user.save(update_fields=["phone_verified_at"])


def _pst_key(token: str) -> str:
    return f"pwd_setup:{token}"


# ------------------------- misc ------------------------------------


def touch_last_seen(user: User) -> None:
    """Обновляет last_seen_at не чаще одного раза в 5 минут."""
    now = timezone.now()
    if user.last_seen_at and (now - user.last_seen_at).total_seconds() < 300:
        return
    User.objects.filter(pk=user.pk).update(last_seen_at=now)
